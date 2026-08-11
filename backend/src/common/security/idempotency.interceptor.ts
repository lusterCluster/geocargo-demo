import { CallHandler, ConflictException, ExecutionContext, Injectable, NestInterceptor } from '@nestjs/common';
import { Request } from 'express';
import { Observable, from, of, switchMap } from 'rxjs';
import { tap } from 'rxjs/operators';
import { createHash } from 'node:crypto';
import { PrismaService } from '../prisma/prisma.service';
import { RequestContextStore } from '../context/request-context';

const TTL_HOURS = 24;
const LEASE_MINUTES = 5;
const MAX_STORED_BYTES = 60_000;

@Injectable()
export class IdempotencyInterceptor implements NestInterceptor {
  constructor(private readonly prisma: PrismaService) {}

  intercept(context: ExecutionContext, next: CallHandler): Observable<unknown> {
    const req = context.switchToHttp().getRequest<Request>();
    const key = req.headers['idempotency-key'] as string | undefined;

    if (!key || !['POST', 'PATCH', 'PUT'].includes(req.method)) return next.handle();
    if (key.length < 8 || key.length > 120) throw new ConflictException('Idempotency-Key invalida');

    const tenantId = RequestContextStore.tenantId();
    const endpoint = `${req.method} ${req.route?.path ?? req.path}`;
    const requestHash = createHash('sha256').update(JSON.stringify(req.body ?? {})).digest('hex');

    /* La clave se acota por agencia: sin esto, otra agencia que use la misma
       cadena recibiria la respuesta ajena. */
    const scopedKey = `${tenantId ?? 'global'}:${key}`;

    return from(this.prisma.idempotencyKey.findUnique({ where: { idemKey: scopedKey } })).pipe(
      switchMap((existing) => {
        if (existing) {
          if (existing.requestHash !== requestHash) {
            throw new ConflictException('La clave de idempotencia ya se uso con otro contenido');
          }

          const leaseExpired = Date.now() - existing.createdAt.getTime() > LEASE_MINUTES * 60_000;

          if (existing.state === 'in_progress' && !leaseExpired) {
            throw new ConflictException('Solicitud en proceso, reintenta en unos segundos');
          }

          if (existing.state === 'completed') {
            return of(existing.responseBody ? JSON.parse(existing.responseBody) : null);
          }

          return from(
            this.prisma.idempotencyKey.update({
              where: { idemKey: scopedKey },
              data: { state: 'in_progress', createdAt: new Date() },
            }),
          ).pipe(switchMap(() => this.execute(next, scopedKey)));
        }

        return from(
          this.prisma.idempotencyKey.create({
            data: {
              idemKey: scopedKey,
              tenantId,
              endpoint,
              requestHash,
              expiresAt: new Date(Date.now() + TTL_HOURS * 3_600_000),
            },
          }),
        ).pipe(switchMap(() => this.execute(next, scopedKey)));
      }),
    );
  }

  private execute(next: CallHandler, scopedKey: string): Observable<unknown> {
    return next.handle().pipe(
      tap({
        next: (body) => {
          const serialized = JSON.stringify(body ?? null);
          this.prisma.idempotencyKey
            .update({
              where: { idemKey: scopedKey },
              data: {
                state: 'completed',
                responseStatus: 200,
                responseBody: serialized.length > MAX_STORED_BYTES ? null : serialized,
              },
            })
            .catch(() => undefined);
        },
        error: () => {
          this.prisma.idempotencyKey
            .update({ where: { idemKey: scopedKey }, data: { state: 'failed' } })
            .catch(() => undefined);
        },
      }),
    );
  }
}
