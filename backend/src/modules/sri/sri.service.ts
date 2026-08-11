import { InjectQueue } from '@nestjs/bullmq';
import { BadRequestException, Injectable, Logger } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { Queue } from 'bullmq';
import { createHash, randomInt } from 'node:crypto';
import { PrismaService } from '../../common/prisma/prisma.service';
import { StorageService } from '../../common/storage/storage.service';
import { RequestContextStore } from '../../common/context/request-context';
import { SriXmlService, InvoiceXmlInput } from './sri-xml.service';
import { SriClientService } from './sri-client.service';
import { SriSignerService } from './sri-signer.service';
import { TenantSession } from '../../common/prisma/tenant-session';
import { NotificationsService } from '../notifications/notifications.service';

const MAX_ATTEMPTS = 12;
const BACKOFF_BASE_MS = 4_000;

@Injectable()
export class SriService {
  private readonly logger = new Logger(SriService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantSession: TenantSession,
    private readonly xml: SriXmlService,
    private readonly client: SriClientService,
    private readonly signer: SriSignerService,
    private readonly storage: StorageService,
    private readonly notifications: NotificationsService,
    @InjectQueue('sri') private readonly queue: Queue,
  ) {}

  /**
   * Emision en tiempo real. La resolucion vigente desde enero de 2026 elimino
   * el plazo de cuatro dias: el comprobante viaja al SRI en el momento de emitirse.
   * El cobro al cliente nunca se bloquea: si el SRI no responde, el documento
   * entra en contingencia y se reintenta.
   */
  async issueFromInvoice(invoiceId: string, emissionPointId: number) {
    const tenantId = RequestContextStore.requireTenantId();

    const invoice = await this.prisma.db.invoice.findUniqueOrThrow({
      where: { id: invoiceId },
      include: { invoiceLines: true, customer: true },
    });

    if (invoice.status === 'draft') throw new BadRequestException('Emite la factura antes de enviarla al SRI');

    const existing = await this.prisma.sriDocument.findFirst({
      where: { invoiceId, status: { notIn: ['rejected', 'voided'] } },
    });
    if (existing) return existing;

    const issuer = await this.prisma.sriIssuer.findUniqueOrThrow({ where: { tenantId } });
    if (!issuer.isEnabled) throw new BadRequestException('La agencia no tiene habilitada la emision electronica');

    const certificate = await this.activeCertificate(tenantId);
    const receiver = this.resolveReceiver(invoice.customer, Number(invoice.totalAmount));
    const numericCode = String(randomInt(0, 99_999_999)).padStart(8, '0');
    const issueDate = new Date();

    const [keys] = await this.tenantSession.run((tx) => tx.$queryRaw<{ accessKey: string; sequential: string }[]>`
      DECLARE @key CHAR(49), @seq CHAR(9);
      EXEC sri.sp_build_access_key
        @tenant_id = ${tenantId}, @document_type = '01',
        @emission_point_id = ${emissionPointId}, @issue_date = ${issueDate},
        @numeric_code = ${numericCode},
        @access_key = @key OUTPUT, @sequential = @seq OUTPUT;
      SELECT @key AS accessKey, @seq AS sequential;`);

    const point = await this.prisma.sriEmissionPoint.findUniqueOrThrow({
      where: { id: emissionPointId },
      include: { establishment: true },
    });

    const payload = this.buildPayload(invoice, issuer, receiver, keys, point, issueDate);
    const rawXml = this.xml.buildInvoice(payload);
    const signedXml = await this.signer.sign(rawXml, certificate.secretRef);
    const signedKey = await this.storage.putInternalArtifact(
      `${tenantId}/sri/${keys.accessKey}`,
      Buffer.from(signedXml, 'utf8'),
      `${keys.accessKey}.xml`,
      'application/xml',
    );

    const document = await this.prisma.sriDocument.create({
      data: {
        tenantId,
        invoiceId,
        documentType: '01',
        accessKey: keys.accessKey,
        establishment: point.establishment.code,
        emissionPoint: point.code,
        sequential: keys.sequential,
        environment: issuer.environment,
        issueDate,
        receiverIdType: receiver.idType,
        receiverId: receiver.id,
        receiverName: receiver.name,
        receiverAddress: receiver.address,
        receiverEmail: receiver.email,
        subtotalTaxed: payload.totals.subtotalTaxed,
        subtotalZero: payload.totals.subtotalZero,
        discountTotal: payload.totals.discountTotal,
        ivaTotal: payload.totals.ivaTotal,
        grandTotal: payload.totals.grandTotal,
        status: 'signed',
        signedAt: new Date(),
        certificateId: certificate.id,
        xmlSignedKey: signedKey.key,
        xmlSha256: createHash('sha256').update(signedXml).digest('hex'),
      },
    });

    await this.prisma.sriDocumentLine.createMany({
      data: payload.lines.map((line, index) => ({
        documentId: document.id,
        lineNumber: index + 1,
        mainCode: line.mainCode,
        description: line.description,
        quantity: line.quantity,
        unitPrice: line.unitPrice,
        discount: line.discount,
        lineTotal: line.lineTotal,
        taxPercentageCode: line.taxPercentageCode,
        taxRate: line.taxRate,
        taxBase: line.taxBase,
        taxValue: line.taxValue,
      })),
    });

    await this.queue.add('transmit', { documentId: document.id }, { attempts: 1, removeOnComplete: 100 });
    return document;
  }

  /** Recepcion y autorizacion. Se llama de inmediato y en cada reintento. */
  /**
   * Corre en el trabajador, fuera de cualquier peticion HTTP. Las llamadas al SRI
   * y a S3 quedan fuera de la transaccion: una transaccion abierta esperando a un
   * tercero agota el pool de conexiones bajo carga.
   */
  async transmit(documentId: string): Promise<'authorized' | 'rejected' | 'pending'> {
    const document = await this.prisma.sriDocument.findUniqueOrThrow({ where: { id: documentId } });
    if (document.status === 'authorized') return 'authorized';

    const signedXml = await this.readXml(document.xmlSignedKey!);
    const environment = document.environment as '1' | '2';

    if (document.status === 'signed' || document.status === 'created') {
      const reception = await this.client.sendForReception(signedXml, environment);
      await this.logTransmission(document.id, 'reception', reception.state, reception.durationMs);
      await this.saveMessages(document.id, 'reception', reception.messages);

      if (reception.state === 'DEVUELTA') {
        await this.markRejected(document.id, 'returned');
        return 'rejected';
      }

      await this.prisma.sriDocument.update({
        where: { id: document.id },
        data: { status: 'received', sentAt: new Date() },
      });
    }

    const authorization = await this.client.requestAuthorization(document.accessKey, environment);
    await this.logTransmission(document.id, 'authorization', authorization.state, authorization.durationMs);
    await this.saveMessages(document.id, 'authorization', authorization.messages);

    if (authorization.state === 'AUTORIZADO' && authorization.authorizedXml) {
      const stored = await this.storage.putInternalArtifact(
        `${document.tenantId}/sri/${document.accessKey}`,
        Buffer.from(authorization.authorizedXml, 'utf8'),
        `${document.accessKey}-autorizado.xml`,
        'application/xml',
      );

      await this.prisma.sriDocument.update({
        where: { id: document.id },
        data: {
          status: 'authorized',
          authorizationNumber: authorization.authorizationNumber ?? document.accessKey,
          authorizedAt: authorization.authorizedAt ?? new Date(),
          xmlAuthorizedKey: stored.key,
          transmissionMs: Math.round(Date.now() - document.issuedAt.getTime()),
          contingency: false,
        },
      });

      await this.queue.add('ride', { documentId: document.id });
      await this.deliverToCustomer(document.id);
      return 'authorized';
    }

    if (authorization.state === 'NO AUTORIZADO') {
      await this.markRejected(document.id, 'rejected');
      return 'rejected';
    }

    await this.scheduleRetry(document.id, document.attempts + 1);
    return 'pending';
  }

  @Cron('*/2 * * * *')
  async retryPending(): Promise<void> {
    const pending = await this.prisma.sriDocument.findMany({
      where: {
        status: { in: ['created', 'signed', 'sent', 'received'] },
        attempts: { lt: MAX_ATTEMPTS },
        OR: [{ nextRetryAt: null }, { nextRetryAt: { lte: new Date() } }],
      },
      select: { id: true },
      take: 200,
    });

    for (const document of pending) {
      await this.queue.add('transmit', { documentId: document.id }, { attempts: 1 });
    }

    const stuck = await this.prisma.sriDocument.count({
      where: { status: { in: ['created', 'signed', 'sent', 'received'] }, attempts: { gte: MAX_ATTEMPTS } },
    });

    if (stuck > 0) {
      await this.prisma.securityEvent.create({
        data: {
          eventCode: 'sri_documents_stuck',
          severity: 'high',
          detail: `${stuck} comprobantes no lograron autorizacion tras ${MAX_ATTEMPTS} intentos`,
        },
      });
    }
  }

  @Cron('0 0 8 * * *')
  async alertExpiringCertificates(): Promise<void> {
    const soon = new Date(Date.now() + 30 * 86_400_000);
    const certificates = await this.prisma.sriCertificate.findMany({
      where: { isActive: true, validTo: { lte: soon } },
      include: { tenant: { select: { name: true } } },
    });

    for (const certificate of certificates) {
      const days = Math.ceil((certificate.validTo.getTime() - Date.now()) / 86_400_000);
      await this.prisma.securityEvent.create({
        data: {
          tenantId: certificate.tenantId,
          eventCode: 'sri_certificate_expiring',
          severity: days <= 7 ? 'critical' : 'high',
          detail: `El certificado de ${certificate.tenant.name} vence en ${days} dias`,
        },
      });
    }
  }

  private async scheduleRetry(documentId: string, attempts: number): Promise<void> {
    const delay = Math.min(BACKOFF_BASE_MS * 2 ** Math.min(attempts, 8), 30 * 60_000);

    await this.prisma.sriDocument.update({
      where: { id: documentId },
      data: {
        attempts,
        nextRetryAt: new Date(Date.now() + delay),
        contingency: attempts >= 3,
      },
    });
  }

  private async markRejected(documentId: string, status: 'rejected' | 'returned'): Promise<void> {
    await this.prisma.sriDocument.update({ where: { id: documentId }, data: { status } });

    const messages = await this.prisma.sriDocumentMessage.findMany({
      where: { documentId },
      orderBy: { createdAt: 'desc' },
      take: 3,
    });

    await this.prisma.securityEvent.create({
      data: {
        eventCode: 'sri_document_rejected',
        severity: 'high',
        detail: messages.map((m) => `${m.identifier ?? ''} ${m.message}`).join(' | ').slice(0, 590),
      },
    });
  }

  private async saveMessages(documentId: string, stage: string, messages: { mensaje: string; identificador?: string; informacionAdicional?: string; tipo?: string }[]) {
    if (messages.length === 0) return;

    await this.prisma.sriDocumentMessage.createMany({
      data: messages.map((m) => ({
        documentId,
        stage,
        identifier: m.identificador?.slice(0, 10),
        message: m.mensaje.slice(0, 590),
        additionalInfo: m.informacionAdicional?.slice(0, 590),
        messageType: m.tipo?.slice(0, 20),
      })),
    });
  }

  private async logTransmission(documentId: string, operation: string, state: string, durationMs: number) {
    await this.prisma.sriTransmissionLog.create({
      data: { documentId, operation, endpoint: operation, sriState: state, durationMs },
    });
  }

  private async deliverToCustomer(documentId: string): Promise<void> {
    const document = await this.prisma.sriDocument.findUniqueOrThrow({ where: { id: documentId } });
    if (!document.invoiceId) return;

    const invoice = await this.prisma.invoice.findUniqueOrThrow({ where: { id: document.invoiceId } });

    await this.notifications.dispatch(document.tenantId, 'invoice.authorized', {
      customerId: invoice.customerId,
      variables: {
        number: invoice.number,
        total: Number(invoice.totalAmount).toFixed(2),
        authorization: document.authorizationNumber ?? document.accessKey,
      },
    });
  }

  private resolveReceiver(customer: { documentType: string | null; documentNumber: string | null; firstName: string; lastName: string | null; companyName: string | null; address: string | null; email: string; phone: string | null }, total: number) {
    const number = customer.documentNumber?.replace(/\D/g, '') ?? '';
    const name = customer.companyName ?? `${customer.firstName} ${customer.lastName ?? ''}`.trim();

    if (!number) {
      if (total > 50) {
        throw new BadRequestException('Sobre 50 dolares el SRI exige cedula o RUC del cliente. Completa sus datos.');
      }
      return { idType: '07', id: '9999999999999', name: 'CONSUMIDOR FINAL', address: null, email: customer.email, phone: customer.phone };
    }

    return {
      idType: number.length === 13 ? '04' : number.length === 10 ? '05' : '06',
      id: number,
      name,
      address: customer.address,
      email: customer.email,
      phone: customer.phone,
    };
  }

  private buildPayload(
    invoice: { invoiceLines: { conceptCode: string; description: string; quantity: unknown; unitPrice: unknown; discount: unknown; lineTotal: unknown; taxRate: unknown }[]; totalAmount: unknown; taxAmount: unknown; subtotal: unknown; discountAmount: unknown; dueDate: Date | null },
    issuer: { ruc: string; businessName: string; tradeName: string | null; headOfficeAddress: string; environment: string; keepsAccounting: boolean; specialTaxpayer: string | null; withholdingAgent: string | null; rimpeRegime: string | null },
    receiver: ReturnType<SriService['resolveReceiver']>,
    keys: { accessKey: string; sequential: string },
    point: { code: string; establishment: { code: string; address: string } },
    issueDate: Date,
  ): InvoiceXmlInput {
    const lines = invoice.invoiceLines.map((line) => {
      const rate = Number(line.taxRate);
      const base = Number(line.lineTotal);
      const percentageCode = rate >= 0.15 ? '4' : rate >= 0.05 ? '5' : '0';

      return {
        mainCode: line.conceptCode.slice(0, 25),
        description: line.description.slice(0, 300),
        quantity: Number(line.quantity),
        unitPrice: Number(line.unitPrice),
        discount: Number(line.discount),
        lineTotal: base,
        taxPercentageCode: percentageCode,
        taxRate: rate,
        taxBase: base,
        taxValue: round(base * rate),
      };
    });

    const taxed = round(lines.filter((l) => l.taxRate > 0).reduce((s, l) => s + l.lineTotal, 0));
    const zero = round(lines.filter((l) => l.taxRate === 0).reduce((s, l) => s + l.lineTotal, 0));
    const total = Number(invoice.totalAmount);

    return {
      accessKey: keys.accessKey,
      environment: issuer.environment as '1' | '2',
      issuer,
      establishment: point.establishment.code,
      emissionPoint: point.code,
      sequential: keys.sequential,
      issueDate,
      establishmentAddress: point.establishment.address,
      receiver,
      lines,
      payments: [{ code: '20', total, termDays: invoice.dueDate ? 7 : undefined }],
      totals: {
        subtotalTaxed: taxed,
        subtotalZero: zero,
        subtotalExempt: 0,
        subtotalNoObject: 0,
        discountTotal: Number(invoice.discountAmount),
        ivaTotal: Number(invoice.taxAmount),
        tipTotal: 0,
        grandTotal: total,
      },
    };
  }

  private async activeCertificate(tenantId: string) {
    const certificate = await this.prisma.sriCertificate.findFirst({
      where: { tenantId, isActive: true, validTo: { gt: new Date() } },
      orderBy: { validTo: 'desc' },
    });

    if (!certificate) throw new BadRequestException('No hay firma electronica vigente para esta agencia');
    return certificate;
  }

  private async readXml(key: string): Promise<string> {
    const url = await this.storage.signedUrl(key, 120);
    const res = await fetch(url);
    return res.text();
  }
}

const round = (value: number): number => Math.round((value + Number.EPSILON) * 100) / 100;
