import { BadRequestException, Injectable } from '@nestjs/common';
import { PrismaService } from '../../common/prisma/prisma.service';
import { TenantSession } from '../../common/prisma/tenant-session';
import { RequestContextStore } from '../../common/context/request-context';
import { TrackingService } from '../tracking/tracking.service';
import { QuoteEngineService } from '../quotes/quote-engine.service';
import { NotificationsService } from '../notifications/notifications.service';

export interface CloseMasterGuideDto {
  freightCost: number;
  customsCost?: number;
  handlingCost?: number;
  departureDate?: Date;
  awbNumber?: string;
  issueInvoices?: boolean;
}

@Injectable()
export class MasterGuidesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantSession: TenantSession,
    private readonly tracking: TrackingService,
    private readonly quotes: QuoteEngineService,
    private readonly notifications: NotificationsService,
  ) {}

  async create(dto: { mode: 'air' | 'sea' | 'ground'; carrierId?: number; originWarehouseId: number; destinationCityId?: number; destinationLabel?: string; departureDate?: Date }) {
    const number = await this.prisma.nextDocumentNumber('master_guide', 'MG');

    return this.prisma.db.masterGuide.create({
      data: {
        number,
        mode: dto.mode,
        carrierId: dto.carrierId ?? null,
        originWarehouseId: dto.originWarehouseId,
        destinationCityId: dto.destinationCityId ?? null,
        destinationLabel: dto.destinationLabel ?? null,
        departureDate: dto.departureDate ?? null,
      },
    });
  }

  async close(masterGuideId: string, dto: CloseMasterGuideDto) {
    const guide = await this.prisma.db.masterGuide.findUniqueOrThrow({
      where: { id: masterGuideId },
      include: { consolidations: { include: { city: true, customer: true } } },
    });

    if (guide.status === 'closed_final') throw new BadRequestException('La guia ya fue cerrada');
    if (guide.consolidations.length === 0) throw new BadRequestException('La guia no tiene consolidaciones asignadas');

    const invoices = dto.issueInvoices === false ? [] : await this.issueInvoices(guide.id);
    const invoicedAmount = invoices.reduce((sum, inv) => sum + Number(inv.totalAmount), 0);

    const updated = await this.prisma.db.masterGuide.update({
      where: { id: guide.id },
      data: {
        status: 'departed',
        awbNumber: dto.awbNumber ?? guide.awbNumber,
        departureDate: dto.departureDate ?? guide.departureDate ?? new Date(),
        freightCost: dto.freightCost,
        customsCost: dto.customsCost ?? 0,
        handlingCost: dto.handlingCost ?? 0,
        invoicedAmount,
        closedAt: new Date(),
      },
    });

    await this.tracking.record('master_guide', guide.id, 'departed', `Guia ${guide.number} despachada`);

    for (const consolidation of guide.consolidations) {
      await this.tracking.record('consolidation', consolidation.id, 'in_transit', 'En transito hacia destino');
      await this.notifications.dispatch(guide.tenantId, 'master_guide.closed', {
        customerId: consolidation.customerId,
        variables: {
          number: consolidation.number,
          destination: guide.destinationLabel ?? consolidation.city?.name ?? '',
        },
      });
    }

    await this.prisma.db.consolidation.updateMany({
      where: { masterGuideId: guide.id },
      data: { status: 'in_transit' },
    });

    return { masterGuide: updated, invoices: invoices.length, invoicedAmount };
  }

  async margin(masterGuideId: string) {
    const rows = await this.prisma.$queryRaw<
      { number: string; totalCost: number; invoicedAmount: number; margin: number; marginRatio: number }[]
    >`SELECT number, total_cost AS totalCost, invoiced_amount AS invoicedAmount, margin, margin_ratio AS marginRatio
      FROM vw_master_guide_margin WHERE master_guide_id = ${masterGuideId}`;
    return rows[0];
  }

  private async issueInvoices(masterGuideId: string) {
    const consolidations = await this.prisma.db.consolidation.findMany({
      where: { masterGuideId },
      include: { city: true },
    });

    const defaults = await this.prisma.defaultCharge.findMany({
      where: { tenantId: RequestContextStore.requireTenantId(), isActive: true },
      orderBy: { sortOrder: 'asc' },
    });

    const issued = [];
    for (const consolidation of consolidations) {
      const already = await this.prisma.db.invoice.findFirst({ where: { consolidationId: consolidation.id } });
      if (already) continue;

      const quote = await this.quotes.calculate({
        originCountry: 'US',
        destinationCountry: consolidation.city?.countryCode ?? 'HN',
        cityId: consolidation.cityId ?? undefined,
        mode: consolidation.mode as 'air' | 'sea' | 'ground',
        weightLb: Number(consolidation.chargeableLb ?? consolidation.weightLb),
        declaredValue: Number(consolidation.declaredValue),
        customerId: consolidation.customerId,
        includeDelivery: true,
      });

      const extras = defaults
        .filter((d) => !quote.lines.some((l) => l.code === d.conceptCode))
        .map((d) => ({
          code: d.conceptCode,
          label: d.description,
          amount: this.applyCharge(d.calcType, Number(d.value), quote.freight, Number(consolidation.declaredValue), Number(consolidation.chargeableLb ?? consolidation.weightLb), consolidation.pieces),
        }))
        .filter((line) => line.amount > 0);

      const lines = [...quote.lines, ...extras];
      const subtotal = round(lines.reduce((sum, l) => sum + l.amount, 0));
      const total = round(subtotal + quote.tax);
      const number = await this.prisma.nextDocumentNumber('invoice', 'CINV');
      const fx = await this.prisma.db.exchangeRate.findFirst({ orderBy: { effectiveFrom: 'desc' } });

      const invoice = await this.tenantSession.run(async (tx) => {
        const created = await tx.invoice.create({
          data: {
            tenantId: consolidation.tenantId,
            number,
            customerId: consolidation.customerId,
            consolidationId: consolidation.id,
            dueDate: new Date(Date.now() + 7 * 86_400_000),
            exchangeRate: fx ? Number(fx.rate) : 1,
            subtotal,
            taxAmount: quote.tax,
            totalAmount: total,
            status: 'issued',
          },
        });

        await tx.invoiceLine.createMany({
          data: lines.map((line) => ({
            invoiceId: created.id,
            conceptCode: line.code,
            description: line.label,
            quantity: 1,
            unitPrice: line.amount,
            lineTotal: line.amount,
          })),
        });

        return created;
      });

      await this.notifications.dispatch(consolidation.tenantId, 'invoice.issued', {
        customerId: consolidation.customerId,
        variables: { number: invoice.number, total: `${total.toFixed(2)} USD` },
      });

      issued.push(invoice);
    }

    return issued;
  }

  private applyCharge(calcType: string, value: number, freight: number, declared: number, units: number, pieces: number): number {
    switch (calcType) {
      case 'percent_freight':
        return round(freight * value);
      case 'percent_declared':
        return round(declared * value);
      case 'per_unit':
        return round(units * value);
      case 'per_piece':
        return round(pieces * value);
      default:
        return round(value);
    }
  }
}

const round = (value: number): number => Math.round((value + Number.EPSILON) * 100) / 100;
