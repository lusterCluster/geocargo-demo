import { useQuery } from '@tanstack/react-query';
import { useMemo, useState } from 'react';
import { api } from '../../lib/api';
import { EmptyState, Stamp } from '../../components/ui/primitives';

interface BoardRow {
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

const WAREHOUSE_ID = Number(import.meta.env.VITE_WAREHOUSE_ID ?? 1);

export function WarehouseBoard() {
  const [agency, setAgency] = useState('');
  const [search, setSearch] = useState('');

  const board = useQuery({
    queryKey: ['warehouse', 'board', agency],
    queryFn: () => api<BoardRow[]>(`/warehouse/${WAREHOUSE_ID}/board${agency ? `?agencyCode=${agency}` : ''}`),
    refetchInterval: 60_000,
  });

  const agencies = useMemo(
    () => [...new Map((board.data ?? []).map((r) => [r.tenant.code, r.tenant])).values()],
    [board.data],
  );

  const rows = (board.data ?? []).filter((r) =>
    search ? `${r.trackingNumber} ${r.receiptNumber} ${r.customer?.lockerCode ?? ''}`.includes(search.toUpperCase()) : true,
  );

  return (
    <div className="mx-auto max-w-[1400px] space-y-6 p-6">
      <header className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <p className="eyebrow">Tablero compartido</p>
          <h1 className="mt-1 text-[2.5rem]">Bodega Miami</h1>
          <p className="mt-2 text-slate">
            Todas las agencias que operan en esta dirección, en una sola vista. El prefijo del casillero manda.
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <label className="sr-only" htmlFor="board-search">
            Buscar por tracking, recibo o casillero
          </label>
          <input
            id="board-search"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Buscar tracking o casillero"
            className="min-h-tap w-64 border border-rule bg-card px-3 font-data text-[0.875rem] uppercase outline-none focus:border-hangar"
          />
        </div>
      </header>

      <div className="flex flex-wrap gap-2" role="group" aria-label="Filtrar por agencia">
        <AgencyChip label="Todas" active={agency === ''} onClick={() => setAgency('')} />
        {agencies.map((a) => (
          <AgencyChip key={a.code} label={a.name} active={agency === a.code} onClick={() => setAgency(a.code)} />
        ))}
      </div>

      {rows.length === 0 ? (
        <EmptyState title="No hay paquetes que coincidan con este filtro." />
      ) : (
        <div className="overflow-x-auto rounded-lg border border-rule bg-card shadow-card">
          <table className="w-full min-w-[880px] text-[0.875rem]">
            <thead>
              <tr className="border-b border-rule bg-[#faf9f6] text-left">
                {['Agencia', 'Recibo', 'Tracking', 'Casillero', 'Cliente', 'Peso', 'Ubicación', 'Días', 'Estado'].map(
                  (h) => (
                    <th key={h} scope="col" className="px-4 py-3 font-display text-eyebrow uppercase text-mute">
                      {h}
                    </th>
                  ),
                )}
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => {
                const days = Math.floor((Date.now() - new Date(row.receivedAt).getTime()) / 86_400_000);
                return (
                  <tr key={row.id} className="border-b border-rule last:border-0 hover:bg-[#faf9f6]">
                    <td className="px-4 py-3">
                      <span className="border-l-[3px] border-hangar pl-2 font-display font-semibold">{row.tenant.code}</span>
                    </td>
                    <td className="px-4 py-3 font-data">{row.receiptNumber}</td>
                    <td className="px-4 py-3 font-data text-slate">{row.trackingNumber}</td>
                    <td className="px-4 py-3 font-data">{row.customer?.lockerCode ?? '—'}</td>
                    <td className="px-4 py-3">
                      {row.customer ? `${row.customer.firstName} ${row.customer.lastName ?? ''}` : 'Sin asignar'}
                    </td>
                    <td className="px-4 py-3 font-data tabular-nums">{Number(row.weightLb).toFixed(2)} lb</td>
                    <td className="px-4 py-3 font-data text-mute">{row.locationBin ?? '—'}</td>
                    <td className={`px-4 py-3 font-data tabular-nums ${days > 30 ? 'text-stamp' : 'text-slate'}`}>
                      {days}
                    </td>
                    <td className="px-4 py-3">
                      <div className="flex items-center gap-2">
                        <Stamp status={row.status} />
                        {!row.hasInvoice && <Stamp tone="warn" label="Sin factura" />}
                      </div>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}

function AgencyChip({ label, active, onClick }: { label: string; active: boolean; onClick: () => void }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={active}
      className={`min-h-tap rounded px-3 font-display text-[0.75rem] uppercase tracking-[0.09em] transition-colors ${
        active ? 'bg-ink text-paper' : 'border border-rule bg-card text-slate hover:border-ink'
      }`}
    >
      {label}
    </button>
  );
}
