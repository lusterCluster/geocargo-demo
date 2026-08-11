import { BadRequestException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../../common/prisma/prisma.service';
import { TenantSession } from '../../common/prisma/tenant-session';
import { RequestContextStore } from '../../common/context/request-context';
import { TrackingService } from '../tracking/tracking.service';
import { NotificationsService } from '../notifications/notifications.service';

export interface IntakeScanDto {
  warehouseId: number;
  trackingNumber: string;
  weightLb?: number;
  lengthIn?: number;
  widthIn?: number;
  heightIn?: number;
  lockerCode?: string;
  labelText?: string;
  deviceId?: string;
  offlineQueuedAt?: string;
  clientReference?: string;
}

interface Candidate {
  tenantId: string;
  tenantCode: string;
  customerId: string;
  lockerCode: string;
  customerName: string;
  confidence: number;
  source: 'pre_alert' | 'locker_label' | 'fuzzy';
}

const MIN_FUZZY_CONFIDENCE = 0.72;

@Injectable()
export class WarehouseHubService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantSession: TenantSession,
    private readonly tracking: TrackingService,
    private readonly notifications: NotificationsService,
  ) {}

  async intake(dto: IntakeScanDto) {
    const operator = await this.assertOperator(dto.warehouseId);
    const tracking = dto.trackingNumber.trim().toUpperCase();

    const existing = await this.prisma.package.findFirst({
      where: { trackingNumber: tracking, status: { notIn: ['cancelled', 'delivered', 'returned'] } },
      include: { tenant: { select: { code: true, name: true } } },
    });

    if (existing) {
      await this.logScan(dto, operator.userId, 'duplicate', existing.tenantId, existing.id, null, null);
      return { result: 'duplicate' as const, agency: existing.tenant.code, receipt: existing.receiptNumber };
    }

    const candidates = await this.resolveCandidates(dto.warehouseId, tracking, dto.lockerCode, dto.labelText);
    const best = candidates[0];

    if (!best || best.confidence < MIN_FUZZY_CONFIDENCE) {
      const orphan = await this.prisma.unidentifiedPackage.create({
        data: {
          warehouseId: dto.warehouseId,
          trackingNumber: tracking,
          weightLb: dto.weightLb ?? 0,
          lengthIn: dto.lengthIn,
          widthIn: dto.widthIn,
          heightIn: dto.heightIn,
          labelText: dto.labelText,
          candidatesJson: JSON.stringify(candidates.slice(0, 5)),
        },
      });

      await this.logScan(dto, operator.userId, 'orphan', null, null, null, null);
      return { result: 'orphan' as const, orphanId: orphan.id, candidates: candidates.slice(0, 5) };
    }

    const created = await this.createForTenant(best, dto, tracking, operator.userId);
    await this.logScan(dto, operator.userId, 'matched', best.tenantId, created.id, best.source, best.confidence);

    return {
      result: 'matched' as const,
      agency: best.tenantCode,
      locker: best.lockerCode,
      customerName: best.customerName,
      receipt: created.receiptNumber,
      confidence: best.confidence,
    };
  }

  async resolveOrphan(orphanId: string, customerId: string) {
    const operator = await this.assertOperator();
    if (!operator.canResolveOrphans) throw new ForbiddenException('Sin permiso para resolver paquetes sin dueño');

    const orphan = await this.prisma.unidentifiedPackage.findUniqueOrThrow({ where: { id: orphanId } });
    if (orphan.status !== 'open') throw new BadRequestException('El paquete ya fue resuelto');

    const customer = await this.prisma.customer.findUniqueOrThrow({
      where: { id: customerId },
      include: { tenant: { select: { code: true } } },
    });

    const linked = await this.prisma.tenantWarehouse.findFirst({
      where: { tenantId: customer.tenantId, warehouseId: orphan.warehouseId },
    });
    if (!linked) throw new BadRequestException('Esa agencia no opera en esta bodega');

    const created = await this.createForTenant(
      {
        tenantId: customer.tenantId,
        tenantCode: customer.tenant.code,
        customerId: customer.id,
        lockerCode: customer.lockerCode,
        customerName: `${customer.firstName} ${customer.lastName ?? ''}`.trim(),
        confidence: 1,
        source: 'locker_label',
      },
      {
        warehouseId: orphan.warehouseId,
        trackingNumber: orphan.trackingNumber,
        weightLb: Number(orphan.weightLb),
        lengthIn: orphan.lengthIn ? Number(orphan.lengthIn) : undefined,
        widthIn: orphan.widthIn ? Number(orphan.widthIn) : undefined,
        heightIn: orphan.heightIn ? Number(orphan.heightIn) : undefined,
      },
      orphan.trackingNumber,
      operator.userId,
    );

    await this.prisma.unidentifiedPackage.update({
      where: { id: orphan.id },
      data: {
        status: 'assigned',
        assignedTenantId: customer.tenantId,
        assignedPackageId: created.id,
        resolvedBy: operator.userId,
        resolvedAt: new Date(),
      },
    });

    return { receipt: created.receiptNumber, agency: customer.tenant.code, locker: customer.lockerCode };
  }

  async board(warehouseId: number, filters: { agencyCode?: string; status?: string; search?: string } = {}) {
    await this.assertOperator(warehouseId);

    return this.prisma.package.findMany({
      where: {
        warehouseId,
        status: filters.status ?? { in: ['unassigned', 'in_warehouse', 'on_hold', 'packed', 'in_consolidation'] },
        ...(filters.agencyCode ? { tenant: { code: filters.agencyCode } } : {}),
        ...(filters.search
          ? {
              OR: [
                { trackingNumber: { contains: filters.search.toUpperCase() } },
                { receiptNumber: { contains: filters.search.toUpperCase() } },
              ],
            }
          : {}),
      },
      orderBy: { receivedAt: 'desc' },
      take: 200,
      select: {
        id: true,
        receiptNumber: true,
        trackingNumber: true,
        status: true,
        weightLb: true,
        locationBin: true,
        receivedAt: true,
        hasInvoice: true,
        tenant: { select: { code: true, name: true } },
        customer: { select: { lockerCode: true, firstName: true, lastName: true } },
      },
    });
  }

  async closeSettlement(warehouseId: number, tenantId: string, period: string) {
    await this.assertOperator(warehouseId);

    const rate = await this.prisma.warehouseHandlingRate.findUniqueOrThrow({
      where: { warehouseId_tenantId: { warehouseId, tenantId } },
    });

    const [from, to] = this.periodRange(period);
    const packages = await this.prisma.package.findMany({
      where: { warehouseId, tenantId, receivedAt: { gte: from, lt: to } },
      select: { id: true, weightLb: true },
    });

    const storage = await this.prisma.storageCharge.aggregate({
      where: { tenantId, period },
      _sum: { amount: true },
    });

    const extras = await this.prisma.packageRequest.count({
      where: { tenantId, status: 'completed', resolvedAt: { gte: from, lt: to }, requestType: { in: ['repack', 'split'] } },
    });

    const weight = packages.reduce((sum, p) => sum + Number(p.weightLb), 0);
    const handling = round(packages.length * Number(rate.feePerPackage) + weight * Number(rate.feePerLb));
    const extrasAmount = round(extras * Number(rate.repackFee));
    const storageAmount = round(Number(storage._sum.amount ?? 0));
    const total = Math.max(round(handling + extrasAmount + storageAmount), Number(rate.monthlyMinimum));

    return this.prisma.warehouseSettlement.upsert({
      where: { warehouseId_tenantId_period: { warehouseId, tenantId, period } },
      create: {
        warehouseId,
        tenantId,
        period,
        packagesCount: packages.length,
        totalWeightLb: weight,
        handlingAmount: handling,
        storageAmount,
        extrasAmount,
        totalAmount: total,
        status: 'closed',
        closedAt: new Date(),
      },
      update: {
        packagesCount: packages.length,
        totalWeightLb: weight,
        handlingAmount: handling,
        storageAmount,
        extrasAmount,
        totalAmount: total,
        status: 'closed',
        closedAt: new Date(),
      },
    });
  }

  private async resolveCandidates(
    warehouseId: number,
    tracking: string,
    lockerCode?: string,
    labelText?: string,
  ): Promise<Candidate[]> {
    const tenants = await this.prisma.tenantWarehouse.findMany({
      where: { warehouseId },
      select: { tenantId: true, tenant: { select: { code: true, lockerPrefix: true } } },
    });
    const tenantIds = tenants.map((t) => t.tenantId);
    if (tenantIds.length === 0) return [];

    const exact = await this.prisma.preAlert.findFirst({
      where: { tenantId: { in: tenantIds }, trackingNumber: tracking, status: 'waiting' },
      include: { customer: true, tenant: { select: { code: true } } },
    });

    if (exact?.customer) {
      return [
        {
          tenantId: exact.tenantId,
          tenantCode: exact.tenant.code,
          customerId: exact.customer.id,
          lockerCode: exact.customer.lockerCode,
          customerName: `${exact.customer.firstName} ${exact.customer.lastName ?? ''}`.trim(),
          confidence: 1,
          source: 'pre_alert',
        },
      ];
    }

    const label = (lockerCode ?? this.extractLocker(labelText, tenants.map((t) => t.tenant.lockerPrefix)))?.toUpperCase();
    if (label) {
      const customer = await this.prisma.customer.findFirst({
        where: { lockerCode: label, tenantId: { in: tenantIds } },
        include: { tenant: { select: { code: true } } },
      });
      if (customer) {
        return [
          {
            tenantId: customer.tenantId,
            tenantCode: customer.tenant.code,
            customerId: customer.id,
            lockerCode: customer.lockerCode,
            customerName: `${customer.firstName} ${customer.lastName ?? ''}`.trim(),
            confidence: 0.98,
            source: 'locker_label',
          },
        ];
      }
    }

    const tail = tracking.slice(-8);
    const near = await this.prisma.preAlert.findMany({
      where: { tenantId: { in: tenantIds }, status: 'waiting', trackingNumber: { endsWith: tail.slice(-5) } },
      include: { customer: true, tenant: { select: { code: true } } },
      take: 25,
    });

    return near
      .filter((p) => p.customer)
      .map((p) => ({
        tenantId: p.tenantId,
        tenantCode: p.tenant.code,
        customerId: p.customer!.id,
        lockerCode: p.customer!.lockerCode,
        customerName: `${p.customer!.firstName} ${p.customer!.lastName ?? ''}`.trim(),
        confidence: similarity(tracking, p.trackingNumber),
        source: 'fuzzy' as const,
      }))
      .sort((a, b) => b.confidence - a.confidence);
  }

  private async createForTenant(candidate: Candidate, dto: IntakeScanDto, tracking: string, operatorId: string) {
    const warehouse = await this.prisma.warehouse.findUniqueOrThrow({ where: { id: dto.warehouseId } });
    const receiptNumber = await this.prisma.nextDocumentNumber('receipt', 'WR', candidate.tenantId);

    const volumetricLb =
      dto.lengthIn && dto.widthIn && dto.heightIn
        ? Number(((dto.lengthIn * dto.widthIn * dto.heightIn) / 166).toFixed(3))
        : null;

    const pkg = await this.tenantSession.run(async (tx) => {
      const created = await tx.package.create({
        data: {
          tenantId: candidate.tenantId,
          receiptNumber,
          warehouseId: warehouse.id,
          customerId: candidate.customerId,
          trackingNumber: tracking,
          weightLb: dto.weightLb ?? 0,
          lengthIn: dto.lengthIn,
          widthIn: dto.widthIn,
          heightIn: dto.heightIn,
          volumetricLb,
          chargeableLb: Math.max(dto.weightLb ?? 0, volumetricLb ?? 0),
          status: 'in_warehouse',
          receivedBy: operatorId,
          freeDaysUntil: new Date(Date.now() + warehouse.freeStorageDays * 86_400_000),
        },
      });

      if (candidate.source === 'pre_alert') {
        await tx.preAlert.updateMany({
          where: { tenantId: candidate.tenantId, trackingNumber: tracking, status: 'waiting' },
          data: { status: 'received', matchedPackageId: created.id, receivedAt: new Date() },
        });
      }

      await tx.usageCounter.upsert({
        where: {
          tenantId_period_metric: {
            tenantId: candidate.tenantId,
            period: new Date().toISOString().slice(0, 7),
            metric: 'packages',
          },
        },
        create: { tenantId: candidate.tenantId, period: new Date().toISOString().slice(0, 7), metric: 'packages', value: 1 },
        update: { value: { increment: 1 } },
      });

      return created;
    });

    await this.prisma.trackingEvent.create({
      data: {
        tenantId: candidate.tenantId,
        entityType: 'package',
        entityId: pkg.id,
        statusCode: 'received_origin',
        title: 'Recibido en bodega Miami',
        location: `${warehouse.city}, ${warehouse.state}`,
        createdBy: operatorId,
      },
    });

    await this.notifications.dispatch(candidate.tenantId, 'package.received', {
      customerId: candidate.customerId,
      variables: {
        receipt_number: pkg.receiptNumber,
        tracking_number: pkg.trackingNumber,
        weight_lb: String(pkg.weightLb),
      },
    });

    return pkg;
  }

  private extractLocker(labelText: string | undefined, prefixes: string[]): string | null {
    if (!labelText) return null;
    const upper = labelText.toUpperCase();
    for (const prefix of prefixes) {
      const match = upper.match(new RegExp(`\\b${prefix}\\s?-?\\s?(\\d{2,6})\\b`));
      if (match) return `${prefix}${match[1].padStart(3, '0')}`;
    }
    return null;
  }

  private async assertOperator(warehouseId?: number) {
    const ctx = RequestContextStore.get();
    if (!ctx?.userId) throw new ForbiddenException();

    const operator = await this.prisma.warehouseOperator.findFirst({
      where: { userId: ctx.userId, isActive: true, ...(warehouseId ? { warehouseId } : {}) },
    });
    if (!operator) throw new ForbiddenException('El usuario no es operador de esta bodega');

    return { userId: ctx.userId, canResolveOrphans: operator.canResolveOrphans, warehouseId: operator.warehouseId };
  }

  private async logScan(
    dto: IntakeScanDto,
    operatorId: string,
    resolution: string,
    tenantId: string | null,
    packageId: string | null,
    source: string | null,
    confidence: number | null,
  ) {
    await this.prisma.intakeScan.create({
      data: {
        warehouseId: dto.warehouseId,
        trackingNumber: dto.trackingNumber.trim().toUpperCase(),
        operatorUserId: operatorId,
        resolution,
        resolvedTenantId: tenantId,
        resolvedPackageId: packageId,
        matchSource: source,
        matchConfidence: confidence,
        deviceId: dto.deviceId,
        offlineQueuedAt: dto.offlineQueuedAt ? new Date(dto.offlineQueuedAt) : null,
      },
    });
  }

  private periodRange(period: string): [Date, Date] {
    const [year, month] = period.split('-').map(Number);
    return [new Date(Date.UTC(year, month - 1, 1)), new Date(Date.UTC(year, month, 1))];
  }
}

function similarity(a: string, b: string): number {
  if (a === b) return 1;
  const distance = levenshtein(a, b);
  return Math.max(0, 1 - distance / Math.max(a.length, b.length));
}

function levenshtein(a: string, b: string): number {
  const rows = a.length + 1;
  const cols = b.length + 1;
  const matrix = Array.from({ length: rows }, (_, i) => [i, ...Array(cols - 1).fill(0)]);
  for (let j = 1; j < cols; j += 1) matrix[0][j] = j;

  for (let i = 1; i < rows; i += 1) {
    for (let j = 1; j < cols; j += 1) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      matrix[i][j] = Math.min(matrix[i - 1][j] + 1, matrix[i][j - 1] + 1, matrix[i - 1][j - 1] + cost);
    }
  }

  return matrix[rows - 1][cols - 1];
}

const round = (value: number): number => Math.round((value + Number.EPSILON) * 100) / 100;
