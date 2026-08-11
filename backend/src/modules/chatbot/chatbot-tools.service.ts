import { ForbiddenException, Injectable } from '@nestjs/common';
import { PrismaService } from '../../common/prisma/prisma.service';
import { RequestContextStore } from '../../common/context/request-context';
import { QuoteEngineService } from '../quotes/quote-engine.service';
import { PackagesService } from '../warehouse/packages.service';
import { AuthService } from '../auth/auth.service';

type Audience = 'staff' | 'customer';

@Injectable()
export class ChatbotToolsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly quotes: QuoteEngineService,
    private readonly packages: PackagesService,
    private readonly auth: AuthService,
  ) {}

  async available(tenantId: string, audience: Audience) {
    const rows = await this.prisma.chatbotTenantTool.findMany({
      where: { tenantId, isEnabled: true, tool: { audience: { in: [audience, 'both'] } } },
      include: { tool: true },
    });

    const permissions = RequestContextStore.get()?.permissions ?? [];
    return rows
      .map((r) => r.tool)
      .filter((t) => !t.requiredPermission || audience === 'customer' || permissions.includes(t.requiredPermission));
  }

  async execute(code: string, input: Record<string, unknown>, audience: Audience): Promise<unknown> {
    const ctx = RequestContextStore.get()!;
    const tool = await this.prisma.chatbotTool.findUniqueOrThrow({ where: { code } });

    if (tool.audience !== 'both' && tool.audience !== audience) throw new ForbiddenException();
    if (tool.requiredPermission && audience === 'staff' && !ctx.permissions.includes(tool.requiredPermission)) {
      throw new ForbiddenException();
    }

    switch (code) {
      case 'daily_metrics':
        return this.packages.dailyMetrics();

      case 'find_customer': {
        const query = String(input.query ?? '').trim();
        const rows = await this.prisma.db.customer.findMany({
          where: {
            OR: [
              { lockerCode: { contains: query } },
              { firstName: { contains: query } },
              { lastName: { contains: query } },
              { email: { contains: query } },
              { documentNumber: { contains: query } },
            ],
          },
          take: 5,
          select: { id: true, lockerCode: true, firstName: true, lastName: true, email: true, phone: true, balance: true },
        });
        return { count: rows.length, customers: rows };
      }

      case 'find_package': {
        const code2 = String(input.code ?? '').trim().toUpperCase();
        const scope = audience === 'customer' ? { customerId: ctx.customerId! } : {};
        const pkg = await this.prisma.db.package.findFirst({
          where: { ...scope, OR: [{ trackingNumber: code2 }, { receiptNumber: code2 }] },
          include: { customer: { select: { lockerCode: true } } },
        });
        if (!pkg) return { found: false };
        return {
          found: true,
          receipt: pkg.receiptNumber,
          tracking: pkg.trackingNumber,
          status: pkg.status,
          weightLb: pkg.weightLb,
          locker: pkg.customer?.lockerCode,
          receivedAt: pkg.receivedAt,
          hasInvoice: pkg.hasInvoice,
        };
      }

      case 'my_packages': {
        const rows = await this.prisma.db.package.findMany({
          where: { customerId: ctx.customerId!, status: (input.status as string) ?? 'in_warehouse' },
          orderBy: { receivedAt: 'desc' },
          take: 20,
          select: { receiptNumber: true, trackingNumber: true, description: true, weightLb: true, status: true, receivedAt: true, hasInvoice: true },
        });
        return { count: rows.length, packages: rows };
      }

      case 'my_address': {
        const customer = await this.prisma.db.customer.findUniqueOrThrow({ where: { id: ctx.customerId! } });
        return this.auth.buildShippingAddress(ctx.tenantId!, customer.lockerCode, customer);
      }

      case 'quote_shipping': {
        const result = await this.quotes.calculate({
          originCountry: 'US',
          destinationCountry: 'HN',
          cityId: input.cityId as number | undefined,
          mode: ((input.mode as string) ?? 'air') as 'air' | 'sea',
          weightLb: Number(input.weightLb),
          customerId: ctx.customerId ?? undefined,
          includeDelivery: true,
        });
        return { chargeableLb: result.chargeableLb, total: result.total, lines: result.lines, transitDays: result.transitDays };
      }

      case 'pending_invoices': {
        const where =
          audience === 'customer'
            ? { customerId: ctx.customerId!, status: { in: ['issued', 'partial', 'overdue'] } }
            : { status: { in: ['issued', 'partial', 'overdue'] }, ...(input.customerId ? { customerId: input.customerId as string } : {}) };

        const rows = await this.prisma.db.invoice.findMany({
          where,
          take: 20,
          orderBy: { issueDate: 'desc' },
          select: { number: true, issueDate: true, dueDate: true, totalAmount: true, paidAmount: true, status: true },
        });
        return { count: rows.length, invoices: rows };
      }

      case 'warehouse_inventory': {
        const exceededOnly = Boolean(input.exceededOnly);
        const rows = await this.prisma.db.package.findMany({
          where: { status: 'in_warehouse', ...(exceededOnly ? { freeDaysUntil: { lt: new Date() } } : {}) },
          take: 25,
          orderBy: { receivedAt: 'asc' },
          select: { receiptNumber: true, trackingNumber: true, weightLb: true, receivedAt: true, freeDaysUntil: true, locationBin: true },
        });
        return { count: rows.length, packages: rows };
      }

      case 'create_ticket': {
        const number = await this.prisma.nextDocumentNumber('ticket', 'TK');
        const ticket = await this.prisma.supportTicket.create({
          data: {
            tenantId: ctx.tenantId!,
            number,
            customerId: ctx.customerId,
            subject: String(input.subject ?? 'Solicitud desde el asistente').slice(0, 190),
            category: 'chatbot',
            status: 'open',
          },
        });
        if (input.body) {
          await this.prisma.ticketMessage.create({
            data: { ticketId: ticket.id, authorUserId: ctx.userId, authorScope: audience === 'staff' ? 'agency' : 'customer', body: String(input.body) },
          });
        }
        return { number: ticket.number, status: ticket.status };
      }

      default:
        return { error: 'Herramienta no disponible' };
    }
  }
}
