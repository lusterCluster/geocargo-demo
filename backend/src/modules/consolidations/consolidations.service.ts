import { BadRequestException, Injectable } from '@nestjs/common';
import { PrismaService } from '../../common/prisma/prisma.service';
import { TenantSession } from '../../common/prisma/tenant-session';
import { RequestContextStore } from '../../common/context/request-context';
import { TrackingService } from '../tracking/tracking.service';
import { QuoteEngineService } from '../quotes/quote-engine.service';
import { NotificationsService } from '../notifications/notifications.service';

export interface CreateConsolidationDto {
  customerId: string;
  packageIds: string[];
  consigneeId?: string;
  cityId?: number;
  mode: 'air' | 'sea' | 'ground';
  warehouseId: number;
  origin?: 'customer' | 'agency';
}

@Injectable()
export class ConsolidationsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantSession: TenantSession,
    private readonly tracking: TrackingService,
    private readonly quotes: QuoteEngineService,
    private readonly notifications: NotificationsService,
  ) {}

  async create(dto: CreateConsolidationDto) {
    const tenantId = RequestContextStore.requireTenantId();

    const packages = await this.prisma.db.package.findMany({
      where: { id: { in: dto.packageIds }, customerId: dto.customerId, status: 'in_warehouse', consolidationId: null },
    });

    if (packages.length !== dto.packageIds.length) {
      throw new BadRequestException('Uno o mas paquetes no estan disponibles para consolidar');
    }

    const missingInvoice = packages.filter((p) => !p.hasInvoice && Number(p.declaredValue) > 100);
    if (missingInvoice.length) {
      throw new BadRequestException(
        `Falta la factura comercial en: ${missingInvoice.map((p) => p.receiptNumber).join(', ')}`,
      );
    }

    const number = await this.prisma.nextDocumentNumber('consolidation', 'CON');
    const totals = packages.reduce(
      (acc, p) => ({
        pieces: acc.pieces + p.pieces,
        weight: acc.weight + Number(p.weightLb),
        chargeable: acc.chargeable + Number(p.chargeableLb ?? p.weightLb),
        declared: acc.declared + Number(p.declaredValue),
      }),
      { pieces: 0, weight: 0, chargeable: 0, declared: 0 },
    );

    const consolidation = await this.tenantSession.run(async (tx) => {
      const row = await tx.consolidation.create({
        data: {
          tenantId,
          number,
          customerId: dto.customerId,
          consigneeId: dto.consigneeId ?? null,
          warehouseId: dto.warehouseId,
          mode: dto.mode,
          cityId: dto.cityId ?? null,
          pieces: totals.pieces,
          weightLb: totals.weight,
          chargeableLb: totals.chargeable,
          declaredValue: totals.declared,
          origin: dto.origin ?? 'customer',
          createdBy: RequestContextStore.get()?.userId,
        },
      });

      await tx.package.updateMany({
        where: { id: { in: dto.packageIds } },
        data: { consolidationId: row.id, status: 'in_consolidation' },
      });

      return row;
    });

    await this.tracking.record('consolidation', consolidation.id, 'requested', 'Consolidacion solicitada');
    return consolidation;
  }

  async pack(consolidationId: string, weightLb: number, dimensions?: { lengthIn: number; widthIn: number; heightIn: number }) {
    const consolidation = await this.prisma.db.consolidation.findUniqueOrThrow({ where: { id: consolidationId } });

    const volumetricLb = dimensions
      ? Number(((dimensions.lengthIn * dimensions.widthIn * dimensions.heightIn) / 166).toFixed(3))
      : null;

    const updated = await this.prisma.db.consolidation.update({
      where: { id: consolidation.id },
      data: {
        weightLb,
        volumetricLb,
        chargeableLb: Math.max(weightLb, volumetricLb ?? 0),
        status: 'packed',
        packedAt: new Date(),
      },
    });

    await this.tracking.record('consolidation', updated.id, 'packed', 'Empacado y listo para etiquetar');
    return updated;
  }

  async attachToMasterGuide(consolidationIds: string[], masterGuideId: string) {
    const guide = await this.prisma.db.masterGuide.findUniqueOrThrow({ where: { id: masterGuideId } });

    await this.prisma.db.consolidation.updateMany({
      where: { id: { in: consolidationIds }, status: { in: ['packed', 'labeled'] } },
      data: { masterGuideId: guide.id, status: 'shipped', shippedAt: new Date() },
    });

    const totals = await this.prisma.db.consolidation.aggregate({
      where: { masterGuideId: guide.id },
      _sum: { pieces: true, weightLb: true },
    });

    await this.prisma.db.masterGuide.update({
      where: { id: guide.id },
      data: {
        totalPieces: totals._sum.pieces ?? 0,
        totalWeightLb: totals._sum.weightLb ?? 0,
        status: 'closed',
      },
    });

    for (const id of consolidationIds) {
      await this.tracking.record('consolidation', id, 'shipped', `Embarcado en guia ${guide.number}`);
    }

    await this.prisma.db.package.updateMany({
      where: { consolidationId: { in: consolidationIds } },
      data: { status: 'shipped' },
    });
  }

  async receiveAtDestination(number: string) {
    const consolidation = await this.prisma.db.consolidation.findFirstOrThrow({ where: { number } });

    const updated = await this.prisma.db.consolidation.update({
      where: { id: consolidation.id },
      data: { status: 'at_destination', receivedDestAt: new Date() },
    });

    await this.tracking.record('consolidation', updated.id, 'at_destination', 'Recibido en almacen destino');
    await this.notifications.dispatch(updated.tenantId, 'consolidation.ready_for_pickup', {
      customerId: updated.customerId,
      variables: { number: updated.number, total: '' },
    });

    return updated;
  }

  async invoice(consolidationId: string) {
    const consolidation = await this.prisma.db.consolidation.findUniqueOrThrow({
      where: { id: consolidationId },
      include: { packages: true, city: true },
    });

    if (await this.prisma.db.invoice.findFirst({ where: { consolidationId } })) {
      throw new BadRequestException('La consolidacion ya tiene factura emitida');
    }

    const quote = await this.quotes.calculate({
      originCountry: 'US',
      destinationCountry: consolidation.city?.countryCode ?? 'HN',
      cityId: consolidation.cityId ?? undefined,
      mode: consolidation.mode as 'air' | 'sea' | 'ground',
      weightLb: Number(consolidation.weightLb),
      declaredValue: Number(consolidation.declaredValue),
      customerId: consolidation.customerId,
      includeDelivery: true,
    });

    const number = await this.prisma.nextDocumentNumber('invoice', 'CINV');

    return this.tenantSession.run(async (tx) => {
      const invoice = await tx.invoice.create({
        data: {
          tenantId: consolidation.tenantId,
          number,
          customerId: consolidation.customerId,
          consolidationId: consolidation.id,
          dueDate: new Date(Date.now() + 7 * 86_400_000),
          subtotal: quote.subtotal,
          taxAmount: quote.tax,
          totalAmount: quote.total,
          status: 'issued',
        },
      });

      await tx.invoiceLine.createMany({
        data: quote.lines.map((line) => ({
          invoiceId: invoice.id,
          conceptCode: line.code,
          description: line.label,
          quantity: 1,
          unitPrice: line.amount,
          lineTotal: line.amount,
        })),
      });

      return invoice;
    });
  }
}
