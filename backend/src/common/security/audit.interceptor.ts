import { CallHandler, ExecutionContext, Injectable, Logger, NestInterceptor } from '@nestjs/common';
import { Request } from 'express';
import { Observable, tap } from 'rxjs';
import { PrismaService } from '../prisma/prisma.service';
import { RequestContextStore } from '../context/request-context';

const SENSITIVE_ROUTES = [
  { pattern: /\/invoices/, entity: 'invoice' },
  { pattern: /\/payments/, entity: 'payment' },
  { pattern: /\/rates|\/rate-cards/, entity: 'rate_card' },
  { pattern: /\/users|\/roles/, entity: 'user' },
  { pattern: /\/customers/, entity: 'customer' },
  { pattern: /\/sri/, entity: 'sri_document' },
  { pattern: /\/settings|\/branding/, entity: 'tenant_setting' },
];

const REDACT_KEYS = ['password', 'secret', 'token', 'p12', 'cvv', 'cardNumber'];

@Injectable()
export class AuditInterceptor implements NestInterceptor {
  private readonly logger = new Logger(AuditInterceptor.name);

  constructor(private readonly prisma: PrismaService) {}

  intercept(context: ExecutionContext, next: CallHandler): Observable<unknown> {
    const req = context.switchToHttp().getRequest<Request>();
    if (req.method === 'GET' || req.method === 'OPTIONS') return next.handle();

    const match = SENSITIVE_ROUTES.find((route) => route.pattern.test(req.path));
    if (!match) return next.handle();

    return next.handle().pipe(
      tap((result) => {
        const ctx = RequestContextStore.get();
        const entityId =
          (result as { id?: string })?.id ?? (req.params as Record<string, string>)?.id ?? 'desconocido';

        this.prisma.auditLog
          .create({
          data: {
            tenantId: ctx?.tenantId ?? null,
            userId: ctx?.userId ?? null,
            action: `${req.method.toLowerCase()}_${match.entity}`,
            entityType: match.entity,
            entityId: String(entityId).slice(0, 60),
            newValues: JSON.stringify(this.redact(req.body)).slice(0, 8000),
            ipAddress: ctx?.ip,
              userAgent: ctx?.userAgent?.slice(0, 290),
            },
          })
          .catch((error: Error) => this.logger.warn(`No se pudo auditar: ${error.message}`));
      }),
    );
  }

  private redact(payload: unknown): unknown {
    if (!payload || typeof payload !== 'object') return payload;

    return Object.fromEntries(
      Object.entries(payload as Record<string, unknown>).map(([key, value]) => [
        key,
        REDACT_KEYS.some((k) => key.toLowerCase().includes(k)) ? '[oculto]' : value,
      ]),
    );
  }
}
