import {
  Body, Controller, Get, Param, ParseUUIDPipe, Post, Query, UploadedFiles, UseInterceptors,
} from '@nestjs/common';
import { FilesInterceptor } from '@nestjs/platform-express';
import { Throttle } from '@nestjs/throttler';
import { AllowScopes, CurrentUser } from '../../common/auth/guards';
import { RequestContext } from '../../common/context/request-context';
import { PrismaService } from '../../common/prisma/prisma.service';
import { PackagesService } from '../warehouse/packages.service';
import { ConsolidationsService } from '../consolidations/consolidations.service';
import { AuthService } from '../auth/auth.service';
import { TrackingService } from '../tracking/tracking.service';

const UPLOAD_LIMITS = { fileSize: 20 * 1024 * 1024, files: 5 };

@Controller('portal')
@AllowScopes('customer')
export class CustomerPortalController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly packages: PackagesService,
    private readonly consolidations: ConsolidationsService,
    private readonly auth: AuthService,
    private readonly tracking: TrackingService,
  ) {}

  @Get('me')
  async me(@CurrentUser() ctx: RequestContext) {
    const customer = await this.prisma.db.customer.findFirstOrThrow({ where: { id: ctx.customerId! } });
    const address = await this.auth.buildShippingAddress(ctx.tenantId!, customer.lockerCode, customer);
    const [account] = await this.prisma.$queryRaw<{ packagesInWarehouse: number; balanceDue: number }[]>`
      SELECT packages_in_warehouse AS packagesInWarehouse, balance_due AS balanceDue
      FROM vw_customer_account WHERE customer_id = ${customer.id} AND tenant_id = ${ctx.tenantId}`;

    return {
      customer: {
        id: customer.id,
        lockerCode: customer.lockerCode,
        firstName: customer.firstName,
        lastName: customer.lastName,
        email: customer.email,
        phone: customer.phone,
        balance: customer.balance,
        referralCode: customer.referralCode,
      },
      shippingAddress: address,
      account,
    };
  }

  @Get('packages')
  packagesList(@CurrentUser() ctx: RequestContext, @Query('status') status?: string) {
    return this.prisma.db.package.findMany({
      where: { customerId: ctx.customerId!, ...(status ? { status } : {}) },
      orderBy: { receivedAt: 'desc' },
      take: 100,
      select: {
        id: true, receiptNumber: true, trackingNumber: true, description: true, status: true,
        weightLb: true, chargeableLb: true, pieces: true, hasInvoice: true, receivedAt: true, freeDaysUntil: true,
      },
    });
  }

  @Get('packages/:id/media')
  async media(@CurrentUser() ctx: RequestContext, @Param('id', ParseUUIDPipe) id: string) {
    await this.prisma.assertOwnership('package', id, ctx.customerId!);
    return this.packages.listMedia(id, true);
  }

  @Post('packages/:id/invoice')
  @Throttle({ default: { limit: 20, ttl: 3_600_000 } })
  @UseInterceptors(FilesInterceptor('files', 5, { limits: UPLOAD_LIMITS }))
  async uploadInvoice(
    @CurrentUser() ctx: RequestContext,
    @Param('id', ParseUUIDPipe) id: string,
    @UploadedFiles() files: Express.Multer.File[],
  ) {
    await this.prisma.assertOwnership('package', id, ctx.customerId!);
    return this.packages.attachMedia(
      id,
      files.map((f) => ({ buffer: f.buffer, fileName: f.originalname, mimeType: f.mimetype })),
      'invoice',
      'customer',
    );
  }

  @Post('packages/:id/requests')
  async request(
    @CurrentUser() ctx: RequestContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() body: { type: 'repack' | 'split' | 'return' | 'discard' | 'hold' | 'photos'; payload?: Record<string, unknown> },
  ) {
    await this.prisma.assertOwnership('package', id, ctx.customerId!);
    return this.packages.requestAction(id, ctx.customerId!, body.type, body.payload ?? {});
  }

  @Post('consolidations')
  createConsolidation(
    @CurrentUser() ctx: RequestContext,
    @Body() body: { packageIds: string[]; mode: 'air' | 'sea'; consigneeId?: string; cityId?: number; warehouseId: number },
  ) {
    return this.consolidations.create({ ...body, customerId: ctx.customerId!, origin: 'customer' });
  }

  @Get('pre-alerts')
  preAlerts(@CurrentUser() ctx: RequestContext) {
    return this.prisma.db.preAlert.findMany({
      where: { customerId: ctx.customerId! },
      orderBy: { createdAt: 'desc' },
      take: 100,
    });
  }

  @Post('pre-alerts')
  @Throttle({ default: { limit: 60, ttl: 3_600_000 } })
  createPreAlert(
    @CurrentUser() ctx: RequestContext,
    @Body() body: { trackingNumber: string; carrierId?: number; storeName?: string; description?: string; declaredValue?: number },
  ) {
    return this.prisma.db.preAlert.create({
      data: {
        customerId: ctx.customerId!,
        trackingNumber: body.trackingNumber.trim().toUpperCase().slice(0, 80),
        carrierId: body.carrierId,
        storeName: body.storeName?.slice(0, 120),
        description: body.description?.slice(0, 300),
        declaredValue: Math.max(0, Math.min(body.declaredValue ?? 0, 999_999)),
        createdBy: ctx.userId,
      },
    });
  }

  @Get('invoices')
  invoices(@CurrentUser() ctx: RequestContext) {
    return this.prisma.db.invoice.findMany({
      where: { customerId: ctx.customerId! },
      orderBy: { issueDate: 'desc' },
      take: 60,
      include: { invoiceLines: true },
    });
  }

  @Get('wallet')
  wallet(@CurrentUser() ctx: RequestContext) {
    return this.prisma.db.walletTransaction.findMany({
      where: { customerId: ctx.customerId! },
      orderBy: { createdAt: 'desc' },
      take: 50,
    });
  }

  @Get('tracking/:code')
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  track(@Param('code') code: string) {
    return this.tracking.publicLookup(code.slice(0, 60));
  }
}
