import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import type { FormEvent } from 'react';
import { api } from '../../lib/api';
import { Figure, Stamp, Waybill } from '../../components/ui/primitives';

interface IntakeResult {
  result: 'matched' | 'orphan' | 'duplicate';
  agency?: string;
  locker?: string;
  customerName?: string;
  receipt?: string;
  confidence?: number;
  orphanId?: string;
  candidates?: { lockerCode: string; customerName: string; tenantCode: string; confidence: number }[];
}

interface Metrics {
  receivedToday: number;
  unassigned: number;
  inWarehouse: number;
  storageExceeded: number;
}

const WAREHOUSE_ID = Number(import.meta.env.VITE_WAREHOUSE_ID ?? 1);

/* La clave debe repetirse en el reintento del mismo escaneo, no cambiar en
   cada intento: con Date.now() la idempotencia no servia de nada. */
const scanKeys = new Map<string, string>();

function idempotencyKeyFor(tracking: string): string {
  const bucket = Math.floor(Date.now() / 300_000);
  const composite = `${tracking}-${bucket}`;
  if (!scanKeys.has(composite)) scanKeys.set(composite, crypto.randomUUID());
  return scanKeys.get(composite)!;
}

export function QuickReceive() {
  const inputRef = useRef<HTMLInputElement>(null);
  const [tracking, setTracking] = useState('');
  const [feed, setFeed] = useState<(IntakeResult & { at: Date; tracking: string })[]>([]);
  const queryClient = useQueryClient();

  const metrics = useQuery({
    queryKey: ['warehouse', 'metrics'],
    queryFn: () => api<Metrics>('/warehouse/metrics'),
    refetchInterval: 30_000,
  });

  const scan = useMutation({
    mutationFn: (trackingNumber: string) =>
      api<IntakeResult>('/warehouse/intake', {
        method: 'POST',
        headers: { 'idempotency-key': idempotencyKeyFor(trackingNumber) },
        body: JSON.stringify({ trackingNumber, warehouseId: WAREHOUSE_ID }),
      }),
    onSuccess: (result, trackingNumber) => {
      setFeed((prev) => [{ ...result, at: new Date(), tracking: trackingNumber }, ...prev].slice(0, 40));
      void queryClient.invalidateQueries({ queryKey: ['warehouse', 'metrics'] });
    },
  });

  useEffect(() => {
    inputRef.current?.focus();
  }, [feed.length]);

  const submit = (event: FormEvent) => {
    event.preventDefault();
    const value = tracking.trim().toUpperCase();
    if (value.length < 6) return;
    scan.mutate(value);
    setTracking('');
  };

  const last = feed[0];

  return (
    <div className="mx-auto grid max-w-[1400px] gap-6 p-6 lg:grid-cols-[minmax(0,1fr)_360px]">
      <div className="space-y-6">
        <header>
          <p className="eyebrow">Bodega Miami · Recepción</p>
          <h1 className="mt-1 text-[2.5rem]">Ingreso rápido</h1>
          <p className="mt-2 max-w-prose text-slate">
            Escanea el tracking. El sistema busca la prealerta en todas las agencias de esta bodega y asigna el paquete
            solo.
          </p>
        </header>

        <form onSubmit={submit} className="waybill">
          <div className="waybill__header">
            <p className="waybill__code">ENTRADA · {WAREHOUSE_ID.toString().padStart(3, '0')}</p>
            <p className="waybill__code">{new Date().toLocaleDateString('es-HN')}</p>
          </div>
          <div className="waybill__perforation" aria-hidden="true" />
          <div className="waybill__body">
            <label htmlFor="tracking" className="eyebrow">
              Número de tracking
            </label>
            <input
              id="tracking"
              ref={inputRef}
              value={tracking}
              onChange={(e) => setTracking(e.target.value)}
              autoComplete="off"
              spellCheck={false}
              inputMode="text"
              placeholder="1Z99A5689962…"
              className="mt-3 w-full border-b-2 border-ink bg-transparent pb-3 font-data text-[2rem] uppercase tracking-[0.14em] outline-none placeholder:text-rule focus:border-hangar"
            />
            <p className="mt-3 text-[0.8125rem] text-mute">
              El cursor vuelve solo. Sin pistola, escribe y presiona Enter.
            </p>
            {scan.isError && (
              <p role="alert" className="mt-3 border-l-[3px] border-stamp bg-stamp-soft px-3 py-2 text-[0.875rem] text-stamp">
                {(scan.error as Error).message}
              </p>
            )}
          </div>
        </form>

        {last && (
          <div aria-live="polite">
            <ScanResult entry={last} />
          </div>
        )}

        <section>
          <h2 className="eyebrow mb-3">Escaneados en esta sesión</h2>
          <div className="overflow-hidden rounded-lg border border-rule bg-card">
            <table className="w-full text-[0.875rem]">
              <caption className="sr-only">Paquetes escaneados en esta sesión</caption>
              <thead>
                <tr className="border-b border-rule bg-[#faf9f6] text-left">
                  {['Hora', 'Tracking', 'Agencia', 'Casillero', 'Resultado'].map((h) => (
                    <th key={h} scope="col" className="px-4 py-2.5 text-eyebrow font-display uppercase text-mute">
                      {h}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {feed.length === 0 && (
                  <tr>
                    <td colSpan={5} className="px-4 py-10 text-center text-mute">
                      Aún no hay escaneos. Empieza con el primer paquete del día.
                    </td>
                  </tr>
                )}
                {feed.map((row, index) => (
                  <tr key={`${row.tracking}-${index}`} className="border-b border-rule last:border-0">
                    <td className="px-4 py-3 font-data text-mute">
                      {row.at.toLocaleTimeString('es-HN', { hour: '2-digit', minute: '2-digit' })}
                    </td>
                    <td className="px-4 py-3 font-data">{row.tracking}</td>
                    <td className="px-4 py-3 font-display font-semibold">{row.agency ?? '—'}</td>
                    <td className="px-4 py-3 font-data">{row.locker ?? '—'}</td>
                    <td className="px-4 py-3">
                      <Stamp
                        tone={row.result === 'matched' ? 'done' : row.result === 'duplicate' ? 'warn' : 'alert'}
                        label={
                          row.result === 'matched' ? 'Asignado' : row.result === 'duplicate' ? 'Duplicado' : 'Sin dueño'
                        }
                      />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <aside className="space-y-4">
        <div className="grid grid-cols-2 gap-5 rounded-lg border border-rule bg-card p-5 shadow-card lg:grid-cols-1">
          <Figure value={metrics.data?.receivedToday} label="Recibidos hoy" />
          <Figure value={metrics.data?.unassigned} label="Sin asignar" tone="warn" hint="Requieren resolución manual" />
          <Figure value={metrics.data?.inWarehouse} label="En bodega" />
          <Figure
            value={metrics.data?.storageExceeded}
            label="Almacenaje vencido"
            tone="alert"
            hint="Ya generan cargo diario"
          />
        </div>
      </aside>
    </div>
  );
}

function ScanResult({ entry }: { entry: IntakeResult & { tracking: string } }) {
  if (entry.result === 'matched') {
    return (
      <Waybill
        code={entry.receipt ?? ''}
        title={entry.customerName ?? 'Cliente'}
        meta={`${entry.agency} · ${entry.locker}`}
        actions={<Stamp tone="done" label="Asignado" />}
      >
        <p className="text-slate">
          Paquete <span className="data">{entry.tracking}</span> registrado y notificado al cliente. Coloca la etiqueta y
          ubícalo en el estante.
        </p>
      </Waybill>
    );
  }

  if (entry.result === 'duplicate') {
    return (
      <Waybill code={entry.receipt ?? ''} title="Ya estaba registrado" actions={<Stamp tone="warn" label="Duplicado" />}>
        <p className="text-slate">
          Este tracking ya existe en {entry.agency}. Verifica si es un reenvío del transportista antes de crear otro
          recibo.
        </p>
      </Waybill>
    );
  }

  return (
    <Waybill code={entry.tracking} title="Sin dueño identificado" actions={<Stamp tone="alert" label="Pendiente" />}>
      <p className="mb-4 text-slate">
        No hay prealerta ni casillero legible. Estos son los candidatos más cercanos:
      </p>
      <ul className="space-y-2">
        {(entry.candidates ?? []).map((c) => (
          <li
            key={c.lockerCode}
            className="flex items-center justify-between gap-4 border border-rule px-3 py-2.5 text-[0.875rem]"
          >
            <span>
              <span className="data font-medium">{c.lockerCode}</span>
              <span className="ml-2 text-slate">{c.customerName}</span>
            </span>
            <span className="data text-mute">
              {c.tenantCode} · {Math.round(c.confidence * 100)}%
            </span>
          </li>
        ))}
        {(entry.candidates ?? []).length === 0 && (
          <li className="border border-dashed border-rule px-3 py-4 text-center text-mute">
            Sin coincidencias. Fotografía la etiqueta y déjalo en la zona de pendientes.
          </li>
        )}
      </ul>
    </Waybill>
  );
}
