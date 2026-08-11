import { distribute, equalsWithin, percent, sum, toCents } from '../src/common/money/money';

describe('Aritmetica de dinero', () => {
  it('no pierde centavos al repartir un total', () => {
    const parts = distribute(100, [1, 1, 1]);
    expect(sum(parts).toFixed(2)).toBe('100.00');
    expect(parts.map((p) => p.toFixed(2))).toEqual(['33.33', '33.33', '33.34']);
  });

  it('redondea mitad arriba como espera contabilidad', () => {
    expect(toCents(2.345).toFixed(2)).toBe('2.35');
    expect(toCents(2.344).toFixed(2)).toBe('2.34');
  });

  it('calcula el IVA sin el error del punto flotante', () => {
    expect(percent(19.99, 0.15).toFixed(2)).toBe('3.00');
    expect(percent(0.1, 0.15).plus(percent(0.2, 0.15)).toFixed(4)).toBe('0.0500');
  });

  it('detecta diferencias por encima de la tolerancia', () => {
    expect(equalsWithin(100.01, 100.0)).toBe(true);
    expect(equalsWithin(100.05, 100.0)).toBe(false);
  });
});
