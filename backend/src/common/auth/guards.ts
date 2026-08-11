import {
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Injectable,
  SetMetadata,
  UnauthorizedException,
  createParamDecorator,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { Request } from 'express';
import { ActorScope, RequestContextStore } from '../context/request-context';

export const PUBLIC_KEY = 'route:public';
export const PERMISSIONS_KEY = 'route:permissions';
export const SCOPES_KEY = 'route:scopes';
export const OWNED_PARAM_KEY = 'route:owned';
export const SKIP_TX_KEY = 'route:skip-transaction';

export const Public = () => SetMetadata(PUBLIC_KEY, true);
export const RequirePermissions = (...permissions: string[]) => SetMetadata(PERMISSIONS_KEY, permissions);
export const AllowScopes = (...scopes: ActorScope[]) => SetMetadata(SCOPES_KEY, scopes);
export const SkipRequestTransaction = () => SetMetadata(SKIP_TX_KEY, true);

export const CurrentUser = createParamDecorator(() => RequestContextStore.get());

interface AccessPayload {
  sub: string;
  tid: string | null;
  cid: string | null;
  scope: ActorScope;
  perms: string[];
  ver: number;
  jti: string;
}

@Injectable()
export class AccessGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly jwt: JwtService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const targets = [context.getHandler(), context.getClass()];
    if (this.reflector.getAllAndOverride<boolean>(PUBLIC_KEY, targets)) return true;

    const req = context.switchToHttp().getRequest<Request>();
    const header = req.headers.authorization;
    if (!header?.startsWith('Bearer ')) throw new UnauthorizedException();

    let payload: AccessPayload;
    try {
      payload = await this.jwt.verifyAsync<AccessPayload>(header.slice(7), {
        algorithms: ['HS256'],
        issuer: 'gerocargo-suite',
        audience: 'gerocargo-api',
        clockTolerance: 5,
      });
    } catch {
      throw new UnauthorizedException('Token invalido o expirado');
    }

    const ctx = RequestContextStore.get();
    if (!ctx) throw new UnauthorizedException();

    if (payload.scope === 'platform' && req.headers['x-platform-confirm'] !== 'true' && req.method !== 'GET') {
      throw new ForbiddenException('Las operaciones de plataforma requieren confirmacion explicita');
    }

    if (payload.scope !== 'platform' && payload.scope !== 'warehouse' && ctx.tenantId && payload.tid !== ctx.tenantId) {
      throw new ForbiddenException('El token no pertenece a esta agencia');
    }

    ctx.userId = payload.sub;
    ctx.customerId = payload.cid;
    ctx.scope = payload.scope;
    ctx.permissions = payload.perms ?? [];
    if (payload.tid) ctx.tenantId = payload.tid;

    const scopes = this.reflector.getAllAndOverride<ActorScope[]>(SCOPES_KEY, targets);
    if (scopes?.length && !scopes.includes(payload.scope)) throw new ForbiddenException();

    const required = this.reflector.getAllAndOverride<string[]>(PERMISSIONS_KEY, targets);
    if (required?.length && payload.scope !== 'platform') {
      if (!required.every((p) => ctx.permissions.includes(p))) {
        throw new ForbiddenException('Permisos insuficientes');
      }
    }

    return true;
  }
}
