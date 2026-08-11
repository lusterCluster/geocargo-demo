import { BadRequestException, Injectable } from '@nestjs/common';
import { create } from 'xmlbuilder2';

export interface InvoiceXmlInput {
  accessKey: string;
  environment: '1' | '2';
  issuer: {
    ruc: string;
    businessName: string;
    tradeName?: string | null;
    headOfficeAddress: string;
    keepsAccounting: boolean;
    specialTaxpayer?: string | null;
    withholdingAgent?: string | null;
    rimpeRegime?: string | null;
  };
  establishment: string;
  emissionPoint: string;
  sequential: string;
  issueDate: Date;
  establishmentAddress: string;
  receiver: {
    idType: string;
    id: string;
    name: string;
    address?: string | null;
    email?: string | null;
    phone?: string | null;
  };
  lines: {
    mainCode: string;
    description: string;
    quantity: number;
    unitPrice: number;
    discount: number;
    lineTotal: number;
    taxPercentageCode: string;
    taxRate: number;
    taxBase: number;
    taxValue: number;
  }[];
  payments: { code: string; total: number; termDays?: number }[];
  totals: {
    subtotalTaxed: number;
    subtotalZero: number;
    subtotalExempt: number;
    subtotalNoObject: number;
    discountTotal: number;
    ivaTotal: number;
    tipTotal: number;
    grandTotal: number;
  };
  additionalInfo?: Record<string, string>;
}

const money = (value: number): string => value.toFixed(2);
const qty = (value: number): string => value.toFixed(6);

@Injectable()
export class SriXmlService {
  buildInvoice(input: InvoiceXmlInput): string {
    this.assertConsistency(input);

    const taxSummary = this.summarizeTaxes(input.lines);

    const doc = create({ version: '1.0', encoding: 'UTF-8' })
      .ele('factura', { id: 'comprobante', version: '2.1.0' });

    const info = doc.ele('infoTributaria');
    info.ele('ambiente').txt(input.environment);
    info.ele('tipoEmision').txt('1');
    info.ele('razonSocial').txt(input.issuer.businessName);
    if (input.issuer.tradeName) info.ele('nombreComercial').txt(input.issuer.tradeName);
    info.ele('ruc').txt(input.issuer.ruc);
    info.ele('claveAcceso').txt(input.accessKey);
    info.ele('codDoc').txt('01');
    info.ele('estab').txt(input.establishment);
    info.ele('ptoEmi').txt(input.emissionPoint);
    info.ele('secuencial').txt(input.sequential);
    info.ele('dirMatriz').txt(input.issuer.headOfficeAddress);
    if (input.issuer.rimpeRegime) info.ele('contribuyenteRimpe').txt(input.issuer.rimpeRegime);
    if (input.issuer.withholdingAgent) info.ele('agenteRetencion').txt(input.issuer.withholdingAgent);

    const detail = doc.ele('infoFactura');
    detail.ele('fechaEmision').txt(this.formatDate(input.issueDate));
    detail.ele('dirEstablecimiento').txt(input.establishmentAddress);
    if (input.issuer.specialTaxpayer) detail.ele('contribuyenteEspecial').txt(input.issuer.specialTaxpayer);
    detail.ele('obligadoContabilidad').txt(input.issuer.keepsAccounting ? 'SI' : 'NO');
    detail.ele('tipoIdentificacionComprador').txt(input.receiver.idType);
    detail.ele('razonSocialComprador').txt(input.receiver.name);
    detail.ele('identificacionComprador').txt(input.receiver.id);
    if (input.receiver.address) detail.ele('direccionComprador').txt(input.receiver.address);
    detail.ele('totalSinImpuestos').txt(
      money(input.totals.subtotalTaxed + input.totals.subtotalZero + input.totals.subtotalExempt + input.totals.subtotalNoObject),
    );
    detail.ele('totalDescuento').txt(money(input.totals.discountTotal));

    const totalWithTaxes = detail.ele('totalConImpuestos');
    for (const tax of taxSummary) {
      const node = totalWithTaxes.ele('totalImpuesto');
      node.ele('codigo').txt('2');
      node.ele('codigoPorcentaje').txt(tax.percentageCode);
      node.ele('baseImponible').txt(money(tax.base));
      node.ele('valor').txt(money(tax.value));
    }

    detail.ele('propina').txt(money(input.totals.tipTotal));
    detail.ele('importeTotal').txt(money(input.totals.grandTotal));
    detail.ele('moneda').txt('DOLAR');

    const payments = detail.ele('pagos');
    for (const payment of input.payments) {
      const node = payments.ele('pago');
      node.ele('formaPago').txt(payment.code);
      node.ele('total').txt(money(payment.total));
      if (payment.termDays) {
        node.ele('plazo').txt(String(payment.termDays));
        node.ele('unidadTiempo').txt('dias');
      }
    }

    const details = doc.ele('detalles');
    for (const line of input.lines) {
      const node = details.ele('detalle');
      node.ele('codigoPrincipal').txt(line.mainCode);
      node.ele('descripcion').txt(line.description);
      node.ele('cantidad').txt(qty(line.quantity));
      node.ele('precioUnitario').txt(qty(line.unitPrice));
      node.ele('descuento').txt(money(line.discount));
      node.ele('precioTotalSinImpuesto').txt(money(line.lineTotal));

      const taxes = node.ele('impuestos').ele('impuesto');
      taxes.ele('codigo').txt('2');
      taxes.ele('codigoPorcentaje').txt(line.taxPercentageCode);
      taxes.ele('tarifa').txt((line.taxRate * 100).toFixed(2));
      taxes.ele('baseImponible').txt(money(line.taxBase));
      taxes.ele('valor').txt(money(line.taxValue));
    }

    const extra = { ...input.additionalInfo };
    if (input.receiver.email) extra.email = input.receiver.email;
    if (input.receiver.phone) extra.telefono = input.receiver.phone;

    if (Object.keys(extra).length > 0) {
      const additional = doc.ele('infoAdicional');
      for (const [name, value] of Object.entries(extra).slice(0, 15)) {
        additional.ele('campoAdicional', { nombre: name.slice(0, 300) }).txt(String(value).slice(0, 300));
      }
    }

    return doc.end({ prettyPrint: false });
  }

  private summarizeTaxes(lines: InvoiceXmlInput['lines']) {
    const grouped = new Map<string, { percentageCode: string; base: number; value: number }>();

    for (const line of lines) {
      const current = grouped.get(line.taxPercentageCode) ?? {
        percentageCode: line.taxPercentageCode,
        base: 0,
        value: 0,
      };
      current.base += line.taxBase;
      current.value += line.taxValue;
      grouped.set(line.taxPercentageCode, current);
    }

    return [...grouped.values()].map((t) => ({
      ...t,
      base: round(t.base),
      value: round(t.value),
    }));
  }

  private assertConsistency(input: InvoiceXmlInput): void {
    const linesTotal = round(input.lines.reduce((sum, l) => sum + l.lineTotal, 0));
    const taxTotal = round(input.lines.reduce((sum, l) => sum + l.taxValue, 0));
    const expected = round(linesTotal + taxTotal + input.totals.tipTotal);

    if (Math.abs(expected - input.totals.grandTotal) > 0.02) {
      throw new BadRequestException(`El total ${input.totals.grandTotal} no cuadra con las lineas (${expected})`);
    }

    const paid = round(input.payments.reduce((sum, p) => sum + p.total, 0));
    if (Math.abs(paid - input.totals.grandTotal) > 0.02) {
      throw new BadRequestException('La suma de las formas de pago no coincide con el total');
    }

    if (input.receiver.idType === '07' && input.totals.grandTotal > 50) {
      throw new BadRequestException('Sobre 50 dolares se debe identificar al comprador, no aplica consumidor final');
    }

    if (input.lines.length === 0) throw new BadRequestException('El comprobante no tiene detalles');
    if (input.lines.length > 1000) throw new BadRequestException('Divide el comprobante: supera el maximo de lineas');
  }

  private formatDate(date: Date): string {
    const day = String(date.getDate()).padStart(2, '0');
    const month = String(date.getMonth() + 1).padStart(2, '0');
    return `${day}/${month}/${date.getFullYear()}`;
  }
}

const round = (value: number): number => Math.round((value + Number.EPSILON) * 100) / 100;
