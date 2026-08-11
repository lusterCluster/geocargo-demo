import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../../common/prisma/prisma.service';
import { TenantSession } from '../../common/prisma/tenant-session';
import { RequestContextStore } from '../../common/context/request-context';
import { StorageService } from '../../common/storage/storage.service';
import { NotificationsService } from '../notifications/notifications.service';
import { TrackingService } from '../tracking/tracking.service';

export interface ScanPackageDto {
  trackingNumber: string;
  warehouseId: number;
  weightLb?: number;
  lengthIn?: number;
  widthIn?: number;
  heightIn?: number;
  pieces?: number;
  description?: string;
  declaredValue?: number;
  lockerCode?: string;
  carrierId?: number;
  locationBin?: string;
}

export interface SplitPackageDto {
  parts: { description: string; weightLb: number; pieces: number; declaredValue?: number }[];
  reason?: string;
}

const VOLUMETRIC_DIVISOR_DEFAULT = 166;

@Injectable()
export class PackagesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantSession: TenantSession,
    private readonly storage: StorageService,
    private readonly notifications: NotificationsService,
    private readonly tracking: TrackingService,
  ) {}

  async scan(dto: ScanPackageDto) {
    const tenantId = RequestContextStore.requireTenantId();
    const tracking = dto.trackingNumber.trim().toUpperCase();

    const duplicate = await this.prisma.db.package.findFirst({
      where: { trackingNumber: tracking, status: { notIn: ['cancelled', 'delivered', 'returned'] } },
    });
    if (duplicate) {
      return { duplicate: true, package: duplicate };
    }

    const preAlert = await this.prisma.db.preAlert.findFirst({
      where: { trackingNumber: tracking, status: 'waiting' },
      include: { customer: true },
    });

    const customer = preAlert
      ? preAlert.customer
      : dto.lockerCode
        ? await this.prisma.db.customer.findFirst({ where: { lockerCode: dto.lockerCode.toUpperCase() } })
        : null;

    const warehouse = await this.prisma.warehouse.findUniqueOrThrow({ where: { id: dto.warehouseId } });
    const receiptNumber = await this.prisma.nextDocumentNumber('receipt', 'WR');
    const metrics = this.computeWeights(dto, VOLUMETRIC_DIVISOR_DEFAULT);

    const created = await this.tenantSession.run(async (tx) => {
      const pkg = await tx.package.create({
        data: {
          tenantId,
          receiptNumber,
          warehouseId: warehouse.id,
          customerId: customer?.id ?? null,
          preAlertId: preAlert?.id ?? null,
          trackingNumber: tracking,
          carrierId: dto.carrierId ?? preAlert?.carrierId ?? null,
          description: dto.description ?? preAlert?.description ?? null,
          pieces: dto.pieces ?? 1,
          weightLb: dto.weightLb ?? 0,
          lengthIn: dto.lengthIn,
          widthIn: dto.widthIn,
          heightIn: dto.heightIn,
          volumetricLb: metrics.volumetricLb,
          chargeableLb: metrics.chargeableLb,
          declaredValue: dto.declaredValue ?? preAlert?.declaredValue ?? 0,
          locationBin: dto.locationBin,
          status: customer ? 'in_warehouse' : 'unassigned',
          receivedBy: RequestContextStore.get()?.userId,
          freeDaysUntil: new Date(Date.now() + warehouse.freeStorageDays * 86_400_000),
        },
      });

      if (preAlert) {
        await tx.preAlert.update({
          where: { id: preAlert.id },
          data: { status: 'received', matchedPackageId: pkg.id, receivedAt: new Date() },
        });
      }

      return pkg;
    });

    await this.tracking.record('package', created.id, 'received_origin', 'Recibido en bodega Miami', {
      location: `${warehouse.city}, ${warehouse.state}`,
    });

    if (customer) {
      await this.notifications.dispatch(tenantId, 'package.received', {
        customerId: customer.id,
        variables: {
          receipt_number: created.receiptNumber,
          tracking_number: created.trackingNumber,
          weight_lb: String(created.weightLb),
        },
      });
    }

    return { duplicate: false, package: created, matchedPreAlert: Boolean(preAlert) };
  }

  async assignCustomer(packageId: string, lockerCode: string) {
    const customer = await this.prisma.db.customer.findFirst({ where: { lockerCode: lockerCode.toUpperCase() } });
    if (!customer) throw new NotFoundException('Casillero no encontrado');

    const pkg = await this.prisma.db.package.update({
      where: { id: packageId },
      data: { customerId: customer.id, status: 'in_warehouse' },
    });

    await this.tracking.record('package', pkg.id, 'assigned', `Asignado al casillero ${customer.lockerCode}`);
    return pkg;
  }

  async attachMedia(
    packageId: string,
    files: { buffer: Buffer; fileName: string; mimeType: string }[],
    mediaType: 'photo' | 'invoice' | 'document' | 'damage_report',
    uploadedByScope: 'agency' | 'customer',
  ) {
    const tenantId = RequestContextStore.requireTenantId();
    const pkg = await this.prisma.db.package.findUniqueOrThrow({ where: { id: packageId } });

    const saved = [];
    for (const file of files) {
      const key = await this.storage.putObject(
        `${tenantId}/packages/${pkg.id}/${mediaType}`,
        file.buffer,
        file.mimeType,
        file.fileName,
      );

      saved.push(
        await this.prisma.packageMedia.create({
          data: {
            tenantId,
            packageId: pkg.id,
            mediaType,
            storageKey: key,
            fileName: file.fileName,
            mimeType: file.mimeType,
            sizeBytes: file.buffer.length,
            uploadedBy: RequestContextStore.get()?.userId,
            uploadedByScope,
          },
        }),
      );
    }

    if (mediaType === 'invoice') {
      await this.prisma.db.package.update({ where: { id: pkg.id }, data: { hasInvoice: true } });
      await this.tracking.record('package', pkg.id, 'invoice_uploaded', 'Factura comercial cargada');
    }

    return saved;
  }

  async listMedia(packageId: string, forCustomer: boolean) {
    const media = await this.prisma.packageMedia.findMany({
      where: { packageId, ...(forCustomer ? { isVisibleCustomer: true } : {}) },
      orderBy: { createdAt: 'desc' },
    });

    return Promise.all(
      media.map(async (m) => ({
        id: m.id,
        mediaType: m.mediaType,
        fileName: m.fileName,
        createdAt: m.createdAt,
        url: await this.storage.signedUrl(m.storageKey, 900),
      })),
    );
  }

  async requestAction(
    packageId: string,
    customerId: string,
    requestType: 'repack' | 'split' | 'return' | 'discard' | 'hold' | 'photos' | 'consolidate',
    payload: Record<string, unknown> = {},
  ) {
    const tenantId = RequestContextStore.requireTenantId();
    const pkg = await this.prisma.db.package.findFirst({ where: { id: packageId, customerId } });
    if (!pkg) throw new NotFoundException('Paquete no encontrado');
    if (!['in_warehouse', 'on_hold'].includes(pkg.status)) {
      throw new BadRequestException('El paquete ya no esta disponible en bodega');
    }

    const feeCode = { repack: 'REPACK', split: 'SPLIT', return: 'RETURN' }[requestType as string];
    const surcharge = feeCode
      ? await this.prisma.db.surcharge.findFirst({ where: { code: feeCode, isActive: true } })
      : null;

    const request = await this.prisma.packageRequest.create({
      data: {
        tenantId,
        packageId: pkg.id,
        customerId,
        requestType,
        payloadJson: JSON.stringify(payload),
        quotedFee: surcharge ? Number(surcharge.value) : 0,
      },
    });

    await this.tracking.record('package', pkg.id, `request_${requestType}`, `Solicitud de ${requestType} registrada`, {
      isPublic: true,
    });

    return request;
  }

  async resolveRequest(requestId: string, action: 'approve' | 'reject' | 'complete', note?: string) {
    const request = await this.prisma.packageRequest.findUniqueOrThrow({ where: { id: requestId } });
    const statusMap = { approve: 'approved', reject: 'rejected', complete: 'completed' } as const;

    return this.prisma.packageRequest.update({
      where: { id: request.id },
      data: {
        status: statusMap[action],
        resolutionNote: note,
        resolvedAt: new Date(),
        resolvedBy: RequestContextStore.get()?.userId,
      },
    });
  }

  async split(packageId: string, dto: SplitPackageDto) {
    const tenantId = RequestContextStore.requireTenantId();
    const parent = await this.prisma.db.package.findUniqueOrThrow({ where: { id: packageId } });

    const totalWeight = dto.parts.reduce((sum, p) => sum + p.weightLb, 0);
    if (totalWeight > Number(parent.weightLb) + 0.5) {
      throw new BadRequestException('El peso de las partes supera el peso del paquete original');
    }

    return this.tenantSession.run(async (tx) => {
      const children = [];
      for (const part of dto.parts) {
        const receiptNumber = await this.prisma.nextDocumentNumber('receipt', 'WR', tenantId);
        children.push(
          await tx.package.create({
            data: {
              tenantId,
              receiptNumber,
              warehouseId: parent.warehouseId,
              customerId: parent.customerId,
              parentPackageId: parent.id,
              trackingNumber: `${parent.trackingNumber}-${children.length + 1}`,
              description: part.description,
              pieces: part.pieces,
              weightLb: part.weightLb,
              declaredValue: part.declaredValue ?? 0,
              chargeableLb: part.weightLb,
              status: 'in_warehouse',
              hasInvoice: parent.hasInvoice,
              freeDaysUntil: parent.freeDaysUntil,
            },
          }),
        );
      }

      await tx.package.update({
        where: { id: parent.id },
        data: { status: 'cancelled', cancelReason: dto.reason ?? 'Dividido en piezas', cancelledAt: new Date() },
      });

      return children;
    });
  }

  async hold(packageId: string, reason: string) {
    const pkg = await this.prisma.db.package.update({
      where: { id: packageId },
      data: { status: 'on_hold', holdReason: reason, requiresReview: true },
    });
    await this.tracking.record('package', pkg.id, 'on_hold', `Retenido: ${reason}`);
    return pkg;
  }

  async dailyMetrics(warehouseId?: number) {
    const startOfDay = new Date();
    startOfDay.setUTCHours(0, 0, 0, 0);

    const [today, unassigned, inWarehouse, exceeded] = await Promise.all([
      this.prisma.db.package.count({ where: { receivedAt: { gte: startOfDay }, ...(warehouseId ? { warehouseId } : {}) } }),
      this.prisma.db.package.count({ where: { status: 'unassigned' } }),
      this.prisma.db.package.count({ where: { status: 'in_warehouse' } }),
      this.prisma.db.package.count({
        where: { status: 'in_warehouse', freeDaysUntil: { lt: new Date() } },
      }),
    ]);

    return { receivedToday: today, unassigned, inWarehouse, storageExceeded: exceeded };
  }

  private computeWeights(dto: ScanPackageDto, divisor: number) {
    const weightLb = dto.weightLb ?? 0;
    const hasDims = dto.lengthIn && dto.widthIn && dto.heightIn;
    const volumetricLb = hasDims
      ? Number(((dto.lengthIn! * dto.widthIn! * dto.heightIn!) / divisor).toFixed(3))
      : null;

    return { volumetricLb, chargeableLb: Math.max(weightLb, volumetricLb ?? 0) };
  }
}
