import { Injectable, NestMiddleware, NotFoundException } from '@nestjs/common';
import { NextFunction, Request, Response } from 'express';
import { randomUUID } from 'node:crypto';
import { PrismaService } from '../prisma/prisma.service';
import { RequestContextStore } from '../context/request-context';

export interface ResolvedTenant {
  id: string;
  code: string;
  name: string;
  lockerPrefix: string;
  timezone: string;
  baseCurrency: string;
  localCurrency: string | null;
  status: string;
  branding: Record<string, unknown> | null;
}

@Injectable()
export class TenantMiddleware implements NestMiddleware {
  private readonly cache = new Map<string, { value: ResolvedTenant; expiresAt: number }>();
  private readonly ttlMs = 60_000;

  constructor(private readonly prisma: PrismaService) {}

  async use(req: Request, res: Response, next: NextFunction): Promise<void> {
    const key = this.resolveKey(req);
    const tenant = key ? await this.load(key) : null;

    if (key && !tenant) throw new NotFoundException('Agencia no encontrada');
    if (tenant && tenant.status === 'suspended') {
      res.status(423).json({ message: 'La agencia se encuentra suspendida' });
      return;
    }

    const requestId = (req.headers['x-request-id'] as string) ?? randomUUID();
    res.setHeader('x-request-id', requestId);
    (req as Request & { tenant?: ResolvedTenant }).tenant = tenant ?? undefined;

    RequestContextStore.run(
      {
        requestId,
        tenantId: tenant?.id ?? null,
        userId: null,
        customerId: null,
        scope: 'agency',
        permissions: [],
        ip: req.ip,
        userAgent: req.headers['user-agent'],
      },
      () => next(),
    );
  }

  private resolveKey(req: Request): string | null {
    const header = req.headers['x-tenant'] as string | undefined;
    if (header) return `code:${header.toUpperCase()}`;

    const host = (req.headers['x-forwarded-host'] ?? req.headers.host ?? '') as string;
    const hostname = host.split(':')[0].toLowerCase();
    if (!hostname || hostname === 'localhost') return null;
    return `host:${hostname}`;
  }

  private async load(key: string): Promise<ResolvedTenant | null> {
    const cached = this.cache.get(key);
    if (cached && cached.expiresAt > Date.now()) return cached.value;

    const [kind, value] = key.split(':');
    const row = await this.prisma.tenant.findFirst({
      where:
        kind === 'code'
          ? { code: value }
          : { tenantDomains: { some: { hostname: value } } },
      include: { tenantBranding: true },
    });
    if (!row) return null;

    const resolved: ResolvedTenant = {
      id: row.id,
      code: row.code,
      name: row.name,
      lockerPrefix: row.lockerPrefix,
      timezone: row.timezone,
      baseCurrency: row.baseCurrency,
      localCurrency: row.localCurrency,
      status: row.status,
      branding: row.tenantBranding as unknown as Record<string, unknown> | null,
    };

    this.cache.set(key, { value: resolved, expiresAt: Date.now() + this.ttlMs });
    return resolved;
  }
}
