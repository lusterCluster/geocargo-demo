import { Injectable, Logger } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { PrismaService } from '../../common/prisma/prisma.service';
import { TenantSession } from '../../common/prisma/tenant-session';
import { RequestContextStore } from '../../common/context/request-context';
import { NotificationsService } from '../notifications/notifications.service';
import { TrackingService } from '../tracking/tracking.service';

interface RuleConditions {
  status?: string;
  daysUntilFreeEnd?: number;
  daysInWarehouse?: number;
  storageExceeded?: boolean;
  hasInvoice?: boolean;
  minDeclaredValue?: number;
  olderThanDays?: number;
  overdueDays?: number[];
  orphanDays?: number;
}

interface ActionConfig {
  event?: string;
  channels?: ('email' | 'whatsapp' | 'push' | 'inapp')[];
  concept?: string;
  source?: string;
  amount?: number;
  entity?: string;
  status?: string;
  subject?: string;
  priority?: string;
  url?: string;
  note?: string;
}

@Injectable()
export class AutomationEngineService {
  private readonly logger = new Logger(AutomationEngineService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantSession: TenantSession,
    private readonly notifications: NotificationsService,
    private readonly tracking: TrackingService,
  ) {}

  @Cron('0 15 6 * * *')
  async runScheduled(): Promise<void> {
    const rules = await this.prisma.automationRule.findMany({
      where: { isActive: true, triggerType: 'schedule' },
      include: { automationActions: { orderBy: { sortOrder: 'asc' } }, tenant: { select: { id: true, timezone: true } } },
    });

    for (const rule of rules) {
      try {
        const targets = await this.resolveTargets(rule.tenantId, rule.entityType, JSON.parse(rule.conditionsJson ?? '{}'));
        for (const target of targets) {
          if (await this.isInCooldown(rule.id, target.id, rule.cooldownHours)) continue;
          await this.execute(rule, target);
        }

        await this.prisma.automationRule.update({
          where: { id: rule.id },
          data: { lastRunAt: new Date(), runCount: { increment: 1 } },
        });
      } catch (error) {
        this.logger.error(`Regla ${rule.id} fallo: ${(error as Error).message}`);
      }
    }
  }

  async handleEvent(tenantId: string, eventCode: string, entityType: string, entityId: string): Promise<void> {
    const rules = await this.prisma.automationRule.findMany({
      where: { tenantId, isActive: true, triggerType: 'event', triggerEvent: eventCode },
      include: { automationActions: { orderBy: { sortOrder: 'asc' } } },
    });

    for (const rule of rules) {
      await this.execute(rule, { id: entityId, entityType, tenantId });
    }
  }

  private async resolveTargets(tenantId: string, entityType: string | null, conditions: RuleConditions) {
    const now = new Date();

    if (entityType === 'package') {
      if (conditions.orphanDays) {
        const orphans = await this.prisma.unidentifiedPackage.findMany({
          where: { status: 'open', createdAt: { lt: new Date(now.getTime() - conditions.orphanDays * 86_400_000) } },
          take: 200,
        });
        return orphans.map((o) => ({ id: o.id, entityType: 'package', tenantId, customerId: null }));
      }

      const packages = await this.prisma.package.findMany({
        where: {
          tenantId,
          status: conditions.status ?? 'in_warehouse',
          ...(conditions.hasInvoice === false ? { hasInvoice: false } : {}),
          ...(conditions.minDeclaredValue ? { declaredValue: { gte: conditions.minDeclaredValue } } : {}),
          ...(conditions.storageExceeded ? { freeDaysUntil: { lt: now } } : {}),
          ...(conditions.daysUntilFreeEnd
            ? {
                freeDaysUntil: {
                  gte: now,
                  lt: new Date(now.getTime() + conditions.daysUntilFreeEnd * 86_400_000),
                },
              }
            : {}),
          ...(conditions.daysInWarehouse
            ? { receivedAt: { lt: new Date(now.getTime() - conditions.daysInWarehouse * 86_400_000) } }
            : {}),
        },
        select: { id: true, customerId: true, receiptNumber: true, trackingNumber: true, freeDaysUntil: true, warehouseId: true },
        take: 500,
      });

      return packages.map((p) => ({ ...p, entityType: 'package', tenantId }));
    }

    if (entityType === 'pre_alert' && conditions.olderThanDays) {
      const rows = await this.prisma.preAlert.findMany({
        where: {
          tenantId,
          status: 'waiting',
          createdAt: { lt: new Date(now.getTime() - conditions.olderThanDays * 86_400_000) },
        },
        select: { id: true, customerId: true, trackingNumber: true },
        take: 500,
      });
      return rows.map((r) => ({ ...r, entityType: 'pre_alert', tenantId }));
    }

    if (entityType === 'invoice' && conditions.overdueDays) {
      const targets = [];
      for (const days of conditions.overdueDays) {
        const day = new Date(now.getTime() - days * 86_400_000);
        const rows = await this.prisma.invoice.findMany({
          where: {
            tenantId,
            status: { in: ['issued', 'partial'] },
            dueDate: { gte: startOfDay(day), lt: endOfDay(day) },
          },
          select: { id: true, customerId: true, number: true, totalAmount: true, paidAmount: true },
          take: 300,
        });
        targets.push(...rows.map((r) => ({ ...r, entityType: 'invoice', tenantId })));
      }
      return targets;
    }

    return [];
  }

  private async execute(
    rule: { id: number; tenantId: string; automationActions: { actionType: string; configJson: string; stopOnError: boolean }[] },
    target: Record<string, unknown> & { id: string; tenantId: string },
  ) {
    const run = await this.prisma.automationRun.create({
      data: {
        ruleId: rule.id,
        tenantId: rule.tenantId,
        entityType: String(target.entityType ?? ''),
        entityId: target.id,
      },
    });

    let executed = 0;

    try {
      for (const action of rule.automationActions) {
        const config = JSON.parse(action.configJson) as ActionConfig;
        await this.runAction(action.actionType, config, rule.tenantId, target);
        executed += 1;
      }

      await this.prisma.automationRun.update({
        where: { id: run.id },
        data: { status: 'success', actionsExecuted: executed, finishedAt: new Date() },
      });
    } catch (error) {
      await this.prisma.automationRun.update({
        where: { id: run.id },
        data: {
          status: 'failed',
          actionsExecuted: executed,
          errorMessage: (error as Error).message.slice(0, 380),
          finishedAt: new Date(),
        },
      });
    }
  }

  private async runAction(
    type: string,
    config: ActionConfig,
    tenantId: string,
    target: Record<string, unknown> & { id: string },
  ) {
    switch (type) {
      case 'notify':
        if (!config.event || !target.customerId) return;
        await this.notifications.dispatch(tenantId, config.event, {
          customerId: String(target.customerId),
          channels: config.channels,
          variables: {
            receipt_number: String(target.receiptNumber ?? ''),
            tracking_number: String(target.trackingNumber ?? ''),
            number: String(target.number ?? ''),
            total: String(target.totalAmount ?? ''),
            free_until: target.freeDaysUntil ? new Date(String(target.freeDaysUntil)).toLocaleDateString('es') : '',
          },
        });
        return;

      case 'charge_fee':
        await this.chargeStorage(tenantId, target);
        return;

      case 'change_status':
        if (config.entity === 'pre_alert') {
          await this.prisma.preAlert.update({ where: { id: target.id }, data: { status: config.status ?? 'expired' } });
        }
        return;

      case 'create_ticket': {
        const number = await this.prisma.nextDocumentNumber('ticket', 'TK', tenantId);
        await this.prisma.supportTicket.create({
          data: {
            tenantId,
            number,
            customerId: target.customerId ? String(target.customerId) : null,
            subject: config.subject ?? 'Automatizacion',
            category: 'automation',
            priority: config.priority ?? 'normal',
            relatedEntity: String(target.entityType ?? ''),
            relatedId: target.id,
          },
        });
        return;
      }

      case 'add_note':
        await this.prisma.trackingEvent.create({
          data: {
            tenantId,
            entityType: String(target.entityType ?? 'package'),
            entityId: target.id,
            statusCode: 'automation_note',
            title: config.note ?? 'Nota automatica',
            isPublic: false,
          },
        });
        return;

      case 'call_webhook':
        if (!config.url) return;
        await this.prisma.webhookDelivery.create({
          data: {
            endpointId: Number(config.note),
            eventCode: config.event ?? 'automation',
            payload: JSON.stringify({ entityId: target.id, entityType: target.entityType }),
            signature: '',
          },
        });
        return;

      default:
        return;
    }
  }

  private async chargeStorage(tenantId: string, target: Record<string, unknown> & { id: string }) {
    const pkg = await this.prisma.package.findUnique({
      where: { id: target.id },
      select: { id: true, tenantId: true, customerId: true, warehouseId: true, freeDaysUntil: true, status: true },
    });
    if (!pkg?.customerId || !pkg.freeDaysUntil || pkg.status !== 'in_warehouse') return;

    const period = new Date().toISOString().slice(0, 7);
    const already = await this.prisma.storageCharge.findUnique({
      where: { packageId_period: { packageId: pkg.id, period } },
    });
    if (already) return;

    const rate = await this.prisma.warehouseHandlingRate.findFirst({
      where: { warehouseId: pkg.warehouseId, tenantId },
    });
    const dailyRate = Number(rate?.storagePerDay ?? 0);
    if (dailyRate <= 0) return;

    const days = Math.max(0, Math.floor((Date.now() - pkg.freeDaysUntil.getTime()) / 86_400_000));
    if (days <= 0) return;

    const amount = round(days * dailyRate);

    await this.tenantSession.run(async (tx) => {
      await tx.storageCharge.create({
        data: {
          tenantId,
          packageId: pkg.id,
          customerId: pkg.customerId!,
          period,
          chargedDays: days,
          dailyRate,
          amount,
        },
      });

      const customer = await tx.customer.update({
        where: { id: pkg.customerId! },
        data: { balance: { decrement: amount } },
      });

      await tx.walletTransaction.create({
        data: {
          tenantId,
          customerId: pkg.customerId!,
          kind: 'storage_fee',
          amount: -amount,
          balanceAfter: Number(customer.balance),
          referenceType: 'package',
          referenceId: pkg.id,
          description: `Almacenaje ${days} dias`,
        },
      });
    });
  }

  private async isInCooldown(ruleId: number, entityId: string, hours: number): Promise<boolean> {
    if (hours <= 0) return false;
    const since = new Date(Date.now() - hours * 3_600_000);
    const recent = await this.prisma.automationRun.findFirst({
      where: { ruleId, entityId, status: 'success', startedAt: { gte: since } },
    });
    return Boolean(recent);
  }
}

const startOfDay = (d: Date): Date => new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()));
const endOfDay = (d: Date): Date => new Date(startOfDay(d).getTime() + 86_400_000);
const round = (value: number): number => Math.round((value + Number.EPSILON) * 100) / 100;
