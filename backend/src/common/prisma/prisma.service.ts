import { ForbiddenException, INestApplication, Injectable, NotFoundException, OnModuleInit } from '@nestjs/common';
import { Prisma, PrismaClient } from '@prisma/client';
import { RequestContextStore } from '../context/request-context';

const TENANT_SCOPED_MODELS = new Set<string>([
  'Customer', 'Consignee', 'PreAlert', 'Package', 'PackageMedia', 'PackageRequest', 'PackageMovement',
  'Consolidation', 'MasterGuide', 'Shipment', 'PickupOrder', 'TrackingEvent',
  'Invoice', 'InvoiceLine', 'Payment', 'PaymentMethod', 'StorageCharge', 'WalletTransaction',
  'PriceList', 'Rate', 'RateCard', 'Surcharge', 'DefaultCharge', 'City', 'ServiceType', 'Quote',
  'SupportTicket', 'ExchangeRate', 'ApiCredential', 'WebhookEndpoint', 'Notification', 'NotificationSetting',
  'Claim', 'ImportJob', 'AutomationRule', 'AutomationRun', 'Referral', 'ChatbotSession', 'ChatbotRule',
  'ChatbotKnowledge', 'ChatbotQuickAction', 'LandingPage', 'UsageCounter', 'PlatformRequest',
]);

const READ_OPERATIONS = new Set(['findFirst', 'findFirstOrThrow', 'findMany', 'count', 'aggregate', 'groupBy']);
const UNIQUE_READ_OPERATIONS = new Set(['findUnique', 'findUniqueOrThrow']);
const SCOPED_WRITE_OPERATIONS = new Set(['update', 'delete', 'updateMany', 'deleteMany']);

@Injectable()
export class PrismaService extends PrismaClient implements OnModuleInit {
  constructor() {
    super({
      log: process.env.NODE_ENV === 'production' ? ['warn', 'error'] : ['warn', 'error'],
      transactionOptions: { maxWait: 5000, timeout: 15000 },
    });
  }

  async onModuleInit(): Promise<void> {
    await this.$connect();
  }

  async enableShutdownHooks(app: INestApplication): Promise<void> {
    process.on('beforeExit', () => void app.close());
  }

  readonly scoped = this.$extends({
    query: {
      $allModels: {
        async $allOperations({ model, operation, args, query }) {
          if (!model || !TENANT_SCOPED_MODELS.has(model)) return query(args);
          if (RequestContextStore.isPlatform()) return query(args);

          const tenantId = RequestContextStore.requireTenantId();
          const input = { ...(args as Record<string, unknown>) };

          if (operation === 'createMany') {
            const rows = input.data as Record<string, unknown>[];
            input.data = (Array.isArray(rows) ? rows : [rows]).map((row) => ({ ...row, tenantId }));
            return query(input as never);
          }

          if (operation === 'create') {
            input.data = { ...(input.data as object), tenantId };
            return query(input as never);
          }

          if (operation === 'upsert') {
            input.create = { ...(input.create as object), tenantId };
            input.where = { ...(input.where as object), tenantId };
            return query(input as never);
          }

          if (READ_OPERATIONS.has(operation) || SCOPED_WRITE_OPERATIONS.has(operation)) {
            input.where = { ...((input.where as object) ?? {}), tenantId };
            return query(input as never);
          }

          if (UNIQUE_READ_OPERATIONS.has(operation)) {
            const result = (await query(args)) as { tenantId?: string } | null;
            if (result && result.tenantId && result.tenantId !== tenantId) {
              throw new NotFoundException('Recurso no encontrado');
            }
            return result;
          }

          return query(args);
        },
      },
    },
  });

  get db() {
    const ctx = RequestContextStore.get();
    return (ctx?.db as typeof this.scoped) ?? this.scoped;
  }

  async assertOwnership(
    model: 'package' | 'consolidation' | 'invoice' | 'preAlert',
    id: string,
    customerId: string,
  ): Promise<{ id: string }> {
    const tenantId = RequestContextStore.requireTenantId();
    const where = { id, tenantId, customerId };
    const select = { id: true } as const;

    const found = await (model === 'package'
      ? this.package.findFirst({ where, select })
      : model === 'consolidation'
        ? this.consolidation.findFirst({ where, select })
        : model === 'invoice'
          ? this.invoice.findFirst({ where, select })
          : this.preAlert.findFirst({ where, select }));

    if (!found) throw new ForbiddenException('El recurso no pertenece a esta cuenta');
    return found;
  }

  async nextDocumentNumber(docType: string, prefix: string, tenantId?: string): Promise<string> {
    const tenant = tenantId ?? RequestContextStore.requireTenantId();
    const rows = await this.$queryRaw<{ number: string }[]>(Prisma.sql`
      DECLARE @number VARCHAR(30);
      EXEC sp_next_document
        @tenant_id = ${tenant},
        @doc_type = ${docType},
        @prefix = ${prefix},
        @number = @number OUTPUT;
      SELECT @number AS number;
    `);
    return rows[0].number;
  }

  async nextLocker(tenantId: string): Promise<{ lockerCode: string; lockerSeq: number }> {
    const rows = await this.$queryRaw<{ lockerCode: string; lockerSeq: number }[]>(Prisma.sql`
      DECLARE @code VARCHAR(20), @seq INT;
      EXEC sp_next_locker
        @tenant_id = ${tenantId},
        @locker_code = @code OUTPUT,
        @locker_seq = @seq OUTPUT;
      SELECT @code AS lockerCode, @seq AS lockerSeq;
    `);
    return rows[0];
  }

  /** La auditoria nunca viaja dentro de la transaccion del negocio: debe sobrevivir a un rollback. */
  async audit(action: string, entityType: string, entityId: string, before?: unknown, after?: unknown): Promise<void> {
    const ctx = RequestContextStore.get();
    await this.auditLog.create({
      data: {
        tenantId: ctx?.tenantId ?? null,
        userId: ctx?.userId ?? null,
        action,
        entityType,
        entityId,
        oldValues: before ? JSON.stringify(before).slice(0, 8000) : null,
        newValues: after ? JSON.stringify(after).slice(0, 8000) : null,
        ipAddress: ctx?.ip,
        userAgent: ctx?.userAgent?.slice(0, 290),
      },
    });
  }
}
