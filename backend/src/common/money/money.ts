import { Prisma } from '@prisma/client';

export type Money = Prisma.Decimal;

const D = Prisma.Decimal;

export const money = (value: Prisma.Decimal.Value): Money => new D(value);
export const zero = (): Money => new D(0);

/** Redondeo mitad-arriba a dos decimales, el que espera contabilidad. */
export const toCents = (value: Prisma.Decimal.Value): Money => new D(value).toDecimalPlaces(2, D.ROUND_HALF_UP);

export const sum = (values: Prisma.Decimal.Value[]): Money =>
  values.reduce<Money>((acc, v) => acc.plus(new D(v)), new D(0));

export const multiply = (a: Prisma.Decimal.Value, b: Prisma.Decimal.Value): Money => new D(a).times(new D(b));

export const percent = (base: Prisma.Decimal.Value, rate: Prisma.Decimal.Value): Money =>
  toCents(new D(base).times(new D(rate)));

export const max = (a: Prisma.Decimal.Value, b: Prisma.Decimal.Value): Money => {
  const left = new D(a);
  const right = new D(b);
  return left.greaterThan(right) ? left : right;
};

export const equalsWithin = (a: Prisma.Decimal.Value, b: Prisma.Decimal.Value, tolerance = 0.02): boolean =>
  new D(a).minus(new D(b)).abs().lessThanOrEqualTo(new D(tolerance));

/** Reparte un total entre partes sin perder ni ganar centavos. */
export const distribute = (total: Prisma.Decimal.Value, weights: Prisma.Decimal.Value[]): Money[] => {
  const totalWeight = sum(weights);
  if (totalWeight.isZero()) return weights.map(() => zero());

  const amounts = weights.map((w) => toCents(new D(total).times(new D(w)).dividedBy(totalWeight)));
  const difference = new D(total).minus(sum(amounts));

  if (!difference.isZero() && amounts.length > 0) {
    amounts[amounts.length - 1] = amounts[amounts.length - 1].plus(difference);
  }

  return amounts;
};

export const format = (value: Prisma.Decimal.Value, currency = 'USD'): string =>
  `${currency === 'USD' ? '$' : ''}${toCents(value).toFixed(2)}`;
