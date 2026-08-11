import { AsyncLocalStorage } from 'node:async_hooks';

export type ActorScope = 'platform' | 'agency' | 'customer' | 'warehouse';

export interface RequestContext {
  requestId: string;
  tenantId: string | null;
  userId: string | null;
  customerId: string | null;
  scope: ActorScope;
  permissions: string[];
  ip?: string;
  userAgent?: string;
  db?: unknown;
}

const storage = new AsyncLocalStorage<RequestContext>();

export const RequestContextStore = {
  run<T>(ctx: RequestContext, fn: () => T): T {
    return storage.run(ctx, fn);
  },
  get(): RequestContext | undefined {
    return storage.getStore();
  },
  tenantId(): string | null {
    return storage.getStore()?.tenantId ?? null;
  },
  requireTenantId(): string {
    const tenantId = storage.getStore()?.tenantId;
    if (!tenantId) throw new Error('TENANT_CONTEXT_MISSING');
    return tenantId;
  },
  isPlatform(): boolean {
    return storage.getStore()?.scope === 'platform';
  },
};
