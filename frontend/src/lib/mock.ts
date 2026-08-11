/* Capa de demostración.
   Se activa sola cuando no hay VITE_API_URL definida: la consola queda usable
   en un despliegue estático, sin backend, sin base de datos y sin secretos.
   Al definir VITE_API_URL en Vercel, api.ts deja de pasar por aquí. */

export const MOCK_ENABLED = !import.meta.env.VITE_API_URL;

const AGENCIES = [
  { code: 'GCG', name: 'Gerocargo Express' },
  { code: 'AZU', name: 'Azucouriers' },
  { code: 'TGU', name: 'Tegus Cargo' },
] as const;

interface MockRow {
  id: string;
  receiptNumber: string;
  trackingNumber: string;
  status: string;
  weightLb: string;
  locationBin: string | null;
  receivedAt: string;
  hasInvoice: boolean;
  tenant: { code: string; name: string };
  customer: { lockerCode: string; firstName: string; lastName: string | null } | null;
}

const daysAgo = (n: number): string => new Date(Date.now() - n * 86_400_000).toISOString();

/* Prealertas pendientes: un escaneo con uno de estos trackings se asigna solo. */
const PREALERTS: Record<string, { tenant: string; locker: string; name: string }> = {
  '1Z99A5689962': { tenant: 'GCG', locker: 'GCG-1042', name: 'María Alvarado' },
  '1Z99A5689963': { tenant: 'AZU', locker: 'AZU-0318', name: 'Carlos Núñez' },
  '9400111899223': { tenant: 'TGU', locker: 'TGU-2201', name: 'Lucía Fajardo' },
  TBA303911204567: { tenant: 'GCG', locker: 'GCG-0777', name: 'Jorge Medina' },
  TBA303911204568: { tenant: 'AZU', locker: 'AZU-1150', name: 'Ana Peña' },
};

let receiptSeq = 4831;

const board: MockRow[] = [
  {
    id: 'p-1',
    receiptNumber: 'R-004812',
    trackingNumber: '1Z99A5689901',
    status: 'in_warehouse',
    weightLb: '4.35',
    locationBin: 'A-12-3',
    receivedAt: daysAgo(2),
    hasInvoice: true,
    tenant: AGENCIES[0],
    customer: { lockerCode: 'GCG-1042', firstName: 'María', lastName: 'Alvarado' },
  },
  {
    id: 'p-2',
    receiptNumber: 'R-004813',
    trackingNumber: '1Z99A5689902',
    status: 'in_consolidation',
    weightLb: '12.80',
    locationBin: 'B-04-1',
    receivedAt: daysAgo(5),
    hasInvoice: true,
    tenant: AGENCIES[1],
    customer: { lockerCode: 'AZU-0318', firstName: 'Carlos', lastName: 'Núñez' },
  },
  {
    id: 'p-3',
    receiptNumber: 'R-004814',
    trackingNumber: '9400111899201',
    status: 'unassigned',
    weightLb: '1.90',
    locationBin: null,
    receivedAt: daysAgo(1),
    hasInvoice: false,
    tenant: AGENCIES[2],
    customer: null,
  },
  {
    id: 'p-4',
    receiptNumber: 'R-004815',
    trackingNumber: 'TBA303911204501',
    status: 'packed',
    weightLb: '22.15',
    locationBin: 'C-01-2',
    receivedAt: daysAgo(8),
    hasInvoice: true,
    tenant: AGENCIES[0],
    customer: { lockerCode: 'GCG-0777', firstName: 'Jorge', lastName: 'Medina' },
  },
  {
    id: 'p-5',
    receiptNumber: 'R-004816',
    trackingNumber: '1Z99A5689903',
    status: 'on_hold',
    weightLb: '7.60',
    locationBin: 'A-08-4',
    receivedAt: daysAgo(41),
    hasInvoice: false,
    tenant: AGENCIES[1],
    customer: { lockerCode: 'AZU-1150', firstName: 'Ana', lastName: 'Peña' },
  },
  {
    id: 'p-6',
    receiptNumber: 'R-004817',
    trackingNumber: '9400111899202',
    status: 'in_transit',
    weightLb: '3.05',
    locationBin: null,
    receivedAt: daysAgo(12),
    hasInvoice: true,
    tenant: AGENCIES[2],
    customer: { lockerCode: 'TGU-2201', firstName: 'Lucía', lastName: 'Fajardo' },
  },
  {
    id: 'p-7',
    receiptNumber: 'R-004818',
    trackingNumber: 'TBA303911204502',
    status: 'ready_for_pickup',
    weightLb: '9.42',
    locationBin: 'D-02-1',
    receivedAt: daysAgo(3),
    hasInvoice: true,
    tenant: AGENCIES[0],
    customer: { lockerCode: 'GCG-1042', firstName: 'María', lastName: 'Alvarado' },
  },
  {
    id: 'p-8',
    receiptNumber: 'R-004819',
    trackingNumber: '1Z99A5689904',
    status: 'delivered',
    weightLb: '5.77',
    locationBin: null,
    receivedAt: daysAgo(35),
    hasInvoice: true,
    tenant: AGENCIES[1],
    customer: { lockerCode: 'AZU-0318', firstName: 'Carlos', lastName: 'Núñez' },
  },
];

let receivedToday = 18;

const agencyName = (code: string): string => AGENCIES.find((a) => a.code === code)?.name ?? code;

const nextReceipt = (): string => `R-${String(++receiptSeq).padStart(6, '0')}`;

function intake(trackingNumber: string) {
  const existing = board.find((r) => r.trackingNumber === trackingNumber);
  if (existing) {
    return {
      result: 'duplicate' as const,
      agency: existing.tenant.code,
      locker: existing.customer?.lockerCode,
      receipt: existing.receiptNumber,
    };
  }

  const prealert = PREALERTS[trackingNumber];
  if (prealert) {
    const [firstName, ...rest] = prealert.name.split(' ');
    const receipt = nextReceipt();
    board.unshift({
      id: `p-${board.length + 1}`,
      receiptNumber: receipt,
      trackingNumber,
      status: 'in_warehouse',
      weightLb: (Math.random() * 18 + 1).toFixed(2),
      locationBin: null,
      receivedAt: new Date().toISOString(),
      hasInvoice: false,
      tenant: { code: prealert.tenant, name: agencyName(prealert.tenant) },
      customer: { lockerCode: prealert.locker, firstName: firstName ?? prealert.name, lastName: rest.join(' ') || null },
    });
    receivedToday += 1;
    return {
      result: 'matched' as const,
      agency: prealert.tenant,
      locker: prealert.locker,
      customerName: prealert.name,
      receipt,
      confidence: 1,
    };
  }

  const receipt = nextReceipt();
  board.unshift({
    id: `p-${board.length + 1}`,
    receiptNumber: receipt,
    trackingNumber,
    status: 'unassigned',
    weightLb: (Math.random() * 12 + 1).toFixed(2),
    locationBin: null,
    receivedAt: new Date().toISOString(),
    hasInvoice: false,
    tenant: AGENCIES[0],
    customer: null,
  });
  receivedToday += 1;

  return {
    result: 'orphan' as const,
    orphanId: `o-${trackingNumber}`,
    candidates: [
      { lockerCode: 'GCG-1042', customerName: 'María Alvarado', tenantCode: 'GCG', confidence: 0.61 },
      { lockerCode: 'AZU-0318', customerName: 'Carlos Núñez', tenantCode: 'AZU', confidence: 0.44 },
      { lockerCode: 'TGU-2201', customerName: 'Lucía Fajardo', tenantCode: 'TGU', confidence: 0.29 },
    ],
  };
}

const delay = (ms: number): Promise<void> => new Promise((resolve) => setTimeout(resolve, ms));

/* Resuelve la ruta como lo haría la API real. Devuelve el cuerpo ya parseado. */
export async function mockRequest<T>(path: string, init: RequestInit): Promise<T> {
  const method = (init.method ?? 'GET').toUpperCase();
  const [route, queryString = ''] = path.split('?');
  const query = new URLSearchParams(queryString);
  const body = typeof init.body === 'string' ? (JSON.parse(init.body) as Record<string, unknown>) : {};

  await delay(220);

  if (method === 'POST' && route === '/auth/login') {
    const email = String(body.email ?? '');
    if (!email.includes('@')) throw new Error('Correo o contraseña incorrectos.');
    return { accessToken: 'demo.token.sin-backend' } as T;
  }

  if (method === 'POST' && route === '/auth/refresh') {
    return { accessToken: 'demo.token.sin-backend' } as T;
  }

  if (method === 'GET' && route === '/tenant/branding') {
    return {
      name: 'Gerocargo Express',
      colorPrimary: '#12324f',
      supportEmail: 'soporte@gerocargo.com',
    } as T;
  }

  if (method === 'GET' && route === '/warehouse/metrics') {
    return {
      receivedToday,
      unassigned: board.filter((r) => r.status === 'unassigned').length,
      inWarehouse: board.filter((r) => !['delivered', 'in_transit', 'cancelled'].includes(r.status)).length,
      storageExceeded: board.filter((r) => Date.now() - new Date(r.receivedAt).getTime() > 30 * 86_400_000).length,
    } as T;
  }

  if (method === 'GET' && /^\/warehouse\/\d+\/board$/.test(route)) {
    const agencyCode = query.get('agencyCode');
    const rows = agencyCode ? board.filter((r) => r.tenant.code === agencyCode) : board;
    return rows.map((r) => ({ ...r })) as T;
  }

  if (method === 'POST' && route === '/warehouse/intake') {
    const trackingNumber = String(body.trackingNumber ?? '').toUpperCase();
    if (trackingNumber.length < 6) throw new Error('El tracking es demasiado corto.');
    return intake(trackingNumber) as T;
  }

  throw new Error(`Ruta no disponible en el modo demostración: ${method} ${route}`);
}
