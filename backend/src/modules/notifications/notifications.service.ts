import { InjectQueue } from '@nestjs/bullmq';
import { Injectable } from '@nestjs/common';
import { Queue } from 'bullmq';
import { PrismaService } from '../../common/prisma/prisma.service';

interface DispatchPayload {
  customerId?: string;
  userId?: string;
  variables: Record<string, string>;
  channels?: ('email' | 'whatsapp' | 'sms' | 'push' | 'inapp')[];
}

@Injectable()
export class NotificationsService {
  constructor(
    private readonly prisma: PrismaService,
    @InjectQueue('notifications') private readonly queue: Queue,
  ) {}

  async dispatch(tenantId: string, eventCode: string, payload: DispatchPayload) {
    const templates = await this.prisma.notificationTemplate.findMany({
      where: {
        eventCode,
        isActive: true,
        OR: [{ tenantId }, { tenantId: null }],
        ...(payload.channels ? { channel: { in: payload.channels } } : {}),
      },
    });

    const customer = payload.customerId
      ? await this.prisma.customer.findUnique({ where: { id: payload.customerId } })
      : null;

    const tenant = await this.prisma.tenant.findUniqueOrThrow({
      where: { id: tenantId },
      include: { tenantBranding: true },
    });

    const variables = {
      ...payload.variables,
      agency_name: tenant.name,
      customer_name: customer ? `${customer.firstName} ${customer.lastName ?? ''}`.trim() : '',
      locker: customer?.lockerCode ?? '',
    };

    const byChannel = new Map<string, (typeof templates)[number]>();
    for (const t of templates) {
      const current = byChannel.get(t.channel);
      if (!current || (t.tenantId && !current.tenantId)) byChannel.set(t.channel, t);
    }

    for (const template of byChannel.values()) {
      const destination =
        template.channel === 'email' ? (customer?.email ?? null) : (customer?.whatsapp ?? customer?.phone ?? null);

      if (!destination && template.channel !== 'inapp') continue;

      const notification = await this.prisma.notification.create({
        data: {
          tenantId,
          customerId: payload.customerId ?? null,
          userId: payload.userId ?? null,
          channel: template.channel,
          eventCode,
          destination,
          subject: template.subject ? render(template.subject, variables) : null,
          body: render(template.body, variables),
        },
      });

      await this.queue.add(
        'send',
        { notificationId: Number(notification.id) },
        { attempts: 5, backoff: { type: 'exponential', delay: 5000 } },
      );
    }
  }
}

const render = (template: string, vars: Record<string, string>): string =>
  template.replace(/\{(\w+)\}/g, (_, key: string) => vars[key] ?? '');
