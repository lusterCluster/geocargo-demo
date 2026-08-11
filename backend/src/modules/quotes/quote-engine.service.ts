import { BadRequestException, Injectable } from '@nestjs/common';
import { PrismaService } from '../../common/prisma/prisma.service';
import { RequestContextStore } from '../../common/context/request-context';

export interface QuoteInput {
  originCountry: string;
  destinationCountry: string;
  cityId?: number;
  mode: 'air' | 'sea' | 'ground';
  weightLb?: number;
  weightKg?: number;
  lengthIn?: number;
  widthIn?: number;
  heightIn?: number;
  declaredValue?: number;
  customerId?: string;
  optionalSurcharges?: string[];
  includeDelivery?: boolean;
}

export interface QuoteLine {
  code: string;
  label: string;
  amount: number;
}

export interface QuoteResult {
  weightLb: number;
  volumetricLb: number | null;
  chargeableLb: number;
  freight: number;
  lines: QuoteLine[];
  subtotal: number;
  tax: number;
  total: number;
  totalLocal: number | null;
  localCurrency: string | null;
  transitDays: number | null;
}

const LB_PER_KG = 2.20462;

@Injectable()
export class QuoteEngineService {
  constructor(private readonly prisma: PrismaService) {}

  async calculate(input: QuoteInput): Promise<QuoteResult> {
    const tenantId = RequestContextStore.requireTenantId();
    const priceListId = await this.resolvePriceList(input.customerId);

    const weightLb = input.weightLb ?? (input.weightKg ? input.weightKg * LB_PER_KG : 0);
    if (weightLb <= 0) throw new BadRequestException('Indique el peso del envio');

    const bracket = await this.prisma.db.rate.findFirst({
      where: {
        priceListId,
        mode: input.mode,
        originCountry: input.originCountry,
        destinationCountry: input.destinationCountry,
        isActive: true,
        OR: [{ cityId: input.cityId ?? null }, { cityId: null }],
      },
      orderBy: [{ cityId: 'desc' }, { weightFrom: 'asc' }],
    });
    if (!bracket) throw new BadRequestException('No hay tarifa configurada para esta ruta');

    const divisor = bracket.volumetricDivisor;
    const volumetricLb =
      input.lengthIn && input.widthIn && input.heightIn
        ? round((input.lengthIn * input.widthIn * input.heightIn) / divisor)
        : null;

    const chargeableLb = round(Math.max(weightLb, volumetricLb ?? 0));

    const applicable = await this.prisma.db.rate.findFirst({
      where: {
        priceListId,
        mode: input.mode,
        originCountry: input.originCountry,
        destinationCountry: input.destinationCountry,
        isActive: true,
        weightFrom: { lte: chargeableLb },
        weightTo: { gte: chargeableLb },
        OR: [{ cityId: input.cityId ?? null }, { cityId: null }],
      },
      orderBy: { cityId: 'desc' },
    });
    const rate = applicable ?? bracket;

    const rawFreight = Number(rate.flatPrice) + chargeableLb * Number(rate.pricePerLb);
    const freight = round(Math.max(rawFreight, Number(rate.minCharge)));

    const surcharges = await this.prisma.db.surcharge.findMany({
      where: {
        isActive: true,
        OR: [{ mode: input.mode }, { mode: null }],
      },
    });

    const lines: QuoteLine[] = [{ code: 'FREIGHT', label: 'Flete', amount: freight }];
    const declared = input.declaredValue ?? 0;
    const optional = new Set(input.optionalSurcharges ?? []);

    for (const s of surcharges) {
      if (s.isOptional && !optional.has(s.code)) continue;

      let amount = 0;
      switch (s.calcType) {
        case 'percent_freight':
          amount = freight * Number(s.value);
          break;
        case 'percent_declared':
          amount = declared * Number(s.value);
          break;
        case 'per_lb':
          amount = chargeableLb * Number(s.value);
          break;
        case 'per_piece':
          amount = Number(s.value);
          break;
        default:
          amount = Number(s.value);
      }

      amount = round(Math.max(amount, Number(s.minAmount)));
      if (amount > 0) lines.push({ code: s.code, label: s.name, amount });
    }

    let transitDays: number | null = null;
    if (input.cityId) {
      const city = await this.prisma.db.city.findUnique({ where: { id: input.cityId } });
      if (city) {
        transitDays = input.mode === 'sea' ? city.transitDaysSea : city.transitDaysAir;
        if (input.includeDelivery && Number(city.deliveryFee) > 0) {
          lines.push({ code: 'DELIVERY', label: `Entrega a domicilio ${city.name}`, amount: round(Number(city.deliveryFee)) });
        }
      }
    }

    const subtotal = round(lines.reduce((sum, l) => sum + l.amount, 0));
    const taxRate = await this.taxRate(tenantId);
    const tax = round(subtotal * taxRate);
    const total = round(subtotal + tax);

    const fx = await this.prisma.db.exchangeRate.findFirst({ orderBy: { effectiveFrom: 'desc' } });

    return {
      weightLb: round(weightLb),
      volumetricLb,
      chargeableLb,
      freight,
      lines,
      subtotal,
      tax,
      total,
      totalLocal: fx ? round(total * Number(fx.rate)) : null,
      localCurrency: fx?.currency ?? null,
      transitDays,
    };
  }

  async save(input: QuoteInput, result: QuoteResult) {
    const number = await this.prisma.nextDocumentNumber('quote', 'QT');

    return this.prisma.db.quote.create({
      data: {
        number,
        customerId: input.customerId ?? null,
        originCountry: input.originCountry,
        destinationCountry: input.destinationCountry,
        cityId: input.cityId ?? null,
        mode: input.mode,
        weightLb: result.weightLb,
        volumetricLb: result.volumetricLb,
        chargeableLb: result.chargeableLb,
        declaredValue: input.declaredValue ?? 0,
        freightAmount: result.freight,
        surchargeAmount: round(result.subtotal - result.freight),
        taxAmount: result.tax,
        totalAmount: result.total,
        breakdownJson: JSON.stringify(result.lines),
        validUntil: new Date(Date.now() + 7 * 86_400_000),
        createdBy: RequestContextStore.get()?.userId,
      },
    });
  }

  private async resolvePriceList(customerId?: string): Promise<number> {
    if (customerId) {
      const customer = await this.prisma.db.customer.findUnique({ where: { id: customerId } });
      if (customer?.priceListId) return customer.priceListId;
    }
    const fallback = await this.prisma.db.priceList.findFirst({ where: { isDefault: true, isActive: true } });
    if (!fallback) throw new BadRequestException('La agencia no tiene lista de precios activa');
    return fallback.id;
  }

  private async taxRate(tenantId: string): Promise<number> {
    const setting = await this.prisma.tenantSetting.findUnique({
      where: { tenantId_settingKey: { tenantId, settingKey: 'tax_rate' } },
    });
    return setting ? Number(setting.settingValue) : 0;
  }
}

const round = (value: number): number => Math.round((value + Number.EPSILON) * 100) / 100;
