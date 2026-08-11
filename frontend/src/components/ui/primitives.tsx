import type { ButtonHTMLAttributes, ReactNode } from 'react';

type Tone = 'neutral' | 'progress' | 'done' | 'warn' | 'alert';

const STATUS_TONE: Record<string, Tone> = {
  unassigned: 'warn',
  in_warehouse: 'progress',
  processing: 'progress',
  on_hold: 'alert',
  in_consolidation: 'progress',
  packed: 'progress',
  shipped: 'progress',
  in_transit: 'progress',
  at_destination: 'progress',
  ready_for_pickup: 'done',
  delivered: 'done',
  paid: 'done',
  issued: 'progress',
  partial: 'warn',
  overdue: 'alert',
  draft: 'neutral',
  cancelled: 'neutral',
  returned: 'alert',
};

const STATUS_LABEL: Record<string, string> = {
  unassigned: 'Sin asignar',
  in_warehouse: 'En bodega',
  processing: 'Procesando',
  on_hold: 'Retenido',
  in_consolidation: 'Consolidando',
  packed: 'Empacado',
  shipped: 'Embarcado',
  in_transit: 'En tránsito',
  at_destination: 'En destino',
  ready_for_pickup: 'Listo para retiro',
  delivered: 'Entregado',
  returned: 'Devuelto',
  cancelled: 'Cancelado',
  draft: 'Borrador',
  issued: 'Enviada',
  partial: 'Pago parcial',
  paid: 'Pagada',
  overdue: 'Vencida',
};

export function Stamp({ status, label, tone }: { status?: string; label?: string; tone?: Tone }) {
  const resolved = tone ?? (status ? STATUS_TONE[status] ?? 'neutral' : 'neutral');
  return <span className={`stamp stamp--${resolved}`}>{label ?? (status ? STATUS_LABEL[status] ?? status : '—')}</span>;
}

export function Waybill({
  code,
  title,
  meta,
  actions,
  children,
}: {
  code: string;
  title: string;
  meta?: string;
  actions?: ReactNode;
  children: ReactNode;
}) {
  return (
    <section className="waybill">
      <header className="waybill__header">
        <div>
          <p className="waybill__code">{code}</p>
          <h2 className="text-[1.375rem] text-paper">{title}</h2>
        </div>
        <div className="flex items-center gap-3">
          {meta && <span className="waybill__code hidden sm:block">{meta}</span>}
          {actions}
        </div>
      </header>
      <div className="waybill__perforation" aria-hidden="true" />
      <div className="waybill__body">{children}</div>
    </section>
  );
}

export function Figure({
  value,
  label,
  hint,
  tone = 'neutral',
}: {
  value: number | string | undefined;
  label: string;
  hint?: string;
  tone?: Tone;
}) {
  const color =
    tone === 'alert' ? 'text-stamp' : tone === 'warn' ? 'text-kraft' : tone === 'done' ? 'text-manifest' : 'text-ink';

  return (
    <div className="rule-label">
      <p className="eyebrow">{label}</p>
      <p className={`font-display text-[2.25rem] leading-none tracking-tight tabular-nums ${color}`}>
        {value ?? '—'}
      </p>
      {hint && <p className="mt-1 text-[0.8125rem] text-mute">{hint}</p>}
    </div>
  );
}

export function Button({
  children,
  variant = 'primary',
  className,
  ...props
}: ButtonHTMLAttributes<HTMLButtonElement> & { variant?: 'primary' | 'ghost' | 'danger' }) {
  const base =
    'inline-flex min-h-tap items-center justify-center gap-2 rounded px-4 font-display text-[0.8125rem] font-semibold uppercase tracking-[0.09em] transition-colors disabled:opacity-45';
  const styles = {
    primary: 'bg-hangar text-paper hover:bg-ink',
    ghost: 'border border-rule bg-card text-ink hover:border-ink',
    danger: 'bg-stamp text-paper hover:bg-ink',
  }[variant];

  /* className del llamador se suma al estilo base, no lo reemplaza. */
  return (
    <button className={`${base} ${styles}${className ? ` ${className}` : ''}`} {...props}>
      {children}
    </button>
  );
}

export function EmptyState({ title, action }: { title: string; action?: ReactNode }) {
  return (
    <div className="flex flex-col items-center gap-3 border border-dashed border-rule px-6 py-12 text-center">
      <p className="font-display text-[1.0625rem] text-slate">{title}</p>
      {action}
    </div>
  );
}
