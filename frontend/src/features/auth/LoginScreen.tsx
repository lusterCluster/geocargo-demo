import { useState } from 'react';
import type { FormEvent } from 'react';
import { api, setAccessToken } from '../../lib/api';
import { Button } from '../../components/ui/primitives';

interface Branding {
  name: string;
  logoUrl?: string;
  colorPrimary?: string;
  supportEmail?: string;
}

export function LoginScreen({ branding }: { branding: Branding }) {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const submit = async (event: FormEvent) => {
    event.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const res = await api<{ accessToken: string }>('/auth/login', {
        method: 'POST',
        body: JSON.stringify({ email, password, scope: 'agency' }),
      });
      setAccessToken(res.accessToken);
      window.location.href = '/panel';
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="grid min-h-screen lg:grid-cols-[1.1fr_1fr]">
      <section className="relative hidden flex-col justify-between bg-ink p-12 text-paper lg:flex">
        <p className="eyebrow text-[#8b95a3]">{branding.name} · Consola de operaciones</p>

        <div>
          <p className="font-data text-[0.8125rem] tracking-[0.24em] text-[#8b95a3]">MIA → TGU · SPS · CCS</p>
          <h1 className="mt-4 max-w-[14ch] text-figure font-extrabold text-paper">
            Cada paquete,
            <br />
            con nombre
            <br />
            y hora.
          </h1>
          <p className="mt-6 max-w-[46ch] text-[1.0625rem] text-[#b9c2cd]">
            Recepción, consolidación, guía máster y cobro en un solo recorrido. Sin hojas de cálculo entre medio.
          </p>
        </div>

        <dl className="grid grid-cols-3 gap-6 border-t border-[#2b323c] pt-8">
          {[
            ['25 s', 'por paquete recibido'],
            ['6', 'fotos por recibo'],
            ['0', 'cajas sin dueño'],
          ].map(([value, label]) => (
            <div key={label}>
              <dd className="font-display text-[1.75rem] tabular-nums text-paper">{value}</dd>
              <dt className="mt-1 text-[0.75rem] leading-tight text-[#8b95a3]">{label}</dt>
            </div>
          ))}
        </dl>
      </section>

      <section className="flex items-center justify-center p-6">
        <div className="w-full max-w-[380px]">
          {branding.logoUrl ? (
            <img src={branding.logoUrl} alt={branding.name} className="mb-8 h-10 w-auto" />
          ) : (
            <p className="mb-8 font-display text-[1.5rem] font-extrabold tracking-tight">{branding.name}</p>
          )}

          <h2 className="text-[1.75rem]">Entrar a la consola</h2>
          <p className="mt-2 text-slate">Usa el correo con el que te dieron acceso.</p>

          <form onSubmit={submit} className="mt-8 space-y-5">
            <Field label="Correo" id="email" type="email" value={email} onChange={setEmail} autoComplete="username" />
            <Field
              label="Contraseña"
              id="password"
              type="password"
              value={password}
              onChange={setPassword}
              autoComplete="current-password"
            />

            {error && (
              <p role="alert" className="border-l-[3px] border-stamp bg-stamp-soft px-3 py-2 text-[0.875rem] text-stamp">
                {error}
              </p>
            )}

            <Button type="submit" disabled={busy} className="w-full">
              {busy ? 'Verificando…' : 'Entrar'}
            </Button>
          </form>

          <p className="mt-6 text-[0.8125rem] text-mute">
            ¿Perdiste el acceso? Escribe a{' '}
            <a className="text-hangar underline underline-offset-2" href={`mailto:${branding.supportEmail}`}>
              {branding.supportEmail}
            </a>
          </p>
        </div>
      </section>
    </main>
  );
}

function Field({
  label,
  id,
  type,
  value,
  onChange,
  autoComplete,
}: {
  label: string;
  id: string;
  type: string;
  value: string;
  onChange: (v: string) => void;
  autoComplete: string;
}) {
  return (
    <div>
      <label htmlFor={id} className="eyebrow">
        {label}
      </label>
      <input
        id={id}
        type={type}
        value={value}
        required
        autoComplete={autoComplete}
        onChange={(e) => onChange(e.target.value)}
        className="mt-2 min-h-tap w-full border border-rule bg-card px-3 text-[1rem] outline-none focus:border-hangar"
      />
    </div>
  );
}
