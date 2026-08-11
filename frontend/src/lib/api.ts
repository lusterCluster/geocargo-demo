import { MOCK_ENABLED, mockRequest } from './mock';

const BASE_URL = import.meta.env.VITE_API_URL ?? '/api/v1';

let accessToken: string | null = null;
let refreshing: Promise<void> | null = null;

export const setAccessToken = (token: string | null): void => {
  accessToken = token;
  /* En modo demostración no hay cookie de refresco, así que la sesión se
     sostiene en sessionStorage para sobrevivir el salto a /panel. */
  if (!MOCK_ENABLED) return;
  if (token) sessionStorage.setItem('demo-session', token);
  else sessionStorage.removeItem('demo-session');
};

export const getDemoSession = (): string | null =>
  MOCK_ENABLED ? sessionStorage.getItem('demo-session') : null;

export const resolveTenantCode = (): string => {
  const override = localStorage.getItem('tenant-override');
  if (override) return override;
  const [sub] = window.location.hostname.split('.');
  return (import.meta.env.VITE_TENANT_CODE ?? sub ?? '').toUpperCase();
};

async function refresh(): Promise<void> {
  refreshing ??= fetch(`${BASE_URL}/auth/refresh`, {
    method: 'POST',
    credentials: 'include',
    headers: { 'x-tenant': resolveTenantCode() },
  })
    .then(async (res) => {
      if (!res.ok) throw new Error('SESSION_EXPIRED');
      const data = (await res.json()) as { accessToken: string };
      accessToken = data.accessToken;
    })
    .finally(() => {
      refreshing = null;
    });

  return refreshing;
}

export async function api<T>(path: string, init: RequestInit = {}, retry = true): Promise<T> {
  /* Sin VITE_API_URL la consola corre contra datos de demostración. */
  if (MOCK_ENABLED) return mockRequest<T>(path, init);

  const headers = new Headers(init.headers);
  headers.set('x-tenant', resolveTenantCode());
  if (accessToken) headers.set('authorization', `Bearer ${accessToken}`);
  if (init.body && !(init.body instanceof FormData)) headers.set('content-type', 'application/json');

  const res = await fetch(`${BASE_URL}${path}`, { ...init, headers, credentials: 'include' });

  if (res.status === 401 && retry) {
    await refresh();
    return api<T>(path, init, false);
  }

  if (!res.ok) {
    const problem = (await res.json().catch(() => ({}))) as { message?: string };
    throw new Error(problem.message ?? `Error ${res.status}`);
  }

  return res.status === 204 ? (undefined as T) : ((await res.json()) as T);
}
