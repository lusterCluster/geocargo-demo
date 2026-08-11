import { Injectable, Logger } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from './prisma.service';
import { RequestContext, RequestContextStore } from '../context/request-context';

type ScopedClient = PrismaService['scoped'];

/**
 * Unidad de trabajo con contexto de agencia.
 *
 * La seguridad a nivel de fila necesita que la sesion tenga el tenant fijado,
 * y con un pool de conexiones eso solo se garantiza dentro de una transaccion
 * interactiva, que reserva una conexion.
 *
 * Regla dura: dentro de run() no se hacen llamadas externas (S3, SRI, modelos).
 * Una transaccion abierta esperando a un tercero agota el pool bajo carga.
 */
@Injectable()
export class TenantSession {
  private readonly logger = new Logger(TenantSession.name);
  private static readonly MAX_MS = 8_000;

  constructor(private readonly prisma: PrismaService) {}

  async run<T>(fn: (tx: ScopedClient) => Promise<T>): Promise<T> {
    const ctx = RequestContextStore.get();
    if (ctx?.db) return fn(ctx.db as ScopedClient);

    return this.prisma.scoped.$transaction(
      async (tx) => {
        await this.applyContext(tx as ScopedClient, ctx);
        if (ctx) ctx.db = tx;
        try {
          return await fn(tx as ScopedClient);
        } finally {
          if (ctx) ctx.db = undefined;
        }
      },
      { timeout: TenantSession.MAX_MS, maxWait: 4_000, isolationLevel: Prisma.TransactionIsolationLevel.ReadCommitted },
    );
  }

  /** Para trabajos de fondo, donde no hay peticion HTTP. */
  async runAs<T>(
    tenantId: string | null,
    scope: 'agency' | 'platform' | 'warehouse',
    fn: (tx: ScopedClient) => Promise<T>,
    userId: string | null = null,
  ): Promise<T> {
    return this.prisma.scoped.$transaction(
      async (tx) => {
        await tx.$executeRaw(
          Prisma.sql`EXEC sec.sp_set_context @tenant_id = ${tenantId}, @scope = ${scope}, @user_id = ${userId};`,
        );
        return fn(tx as ScopedClient);
      },
      { timeout: TenantSession.MAX_MS, maxWait: 4_000 },
    );
  }

  private async applyContext(tx: ScopedClient, ctx: RequestContext | undefined): Promise<void> {
    await (tx as unknown as { $executeRaw: typeof this.prisma.$executeRaw }).$executeRaw(
      Prisma.sql`
        EXEC sec.sp_set_context
          @tenant_id = ${ctx?.tenantId ?? null},
          @scope = ${ctx?.scope ?? 'agency'},
          @user_id = ${ctx?.userId ?? null};`,
    );
  }
}
