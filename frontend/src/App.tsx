import { useEffect, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { api, getDemoSession, setAccessToken } from './lib/api';
import { MOCK_ENABLED } from './lib/mock';
import { LoginScreen } from './features/auth/LoginScreen';
import { QuickReceive } from './features/warehouse/QuickReceive';
import { WarehouseBoard } from './features/warehouse/WarehouseBoard';

interface Branding {
  name: string;
  logoUrl?: string;
  colorPrimary?: string;
  supportEmail?: string;
}

const FALLBACK_BRANDING: Branding = {
  name: 'Gerocargo Express',
  supportEmail: 'soporte@gerocargo.com',
};

type View = 'intake' | 'board';

export function App() {
  const [authenticated, setAuthenticated] = useState(() => Boolean(getDemoSession()));
  const [view, setView] = useState<View>('intake');

  const branding = useQuery({
    queryKey: ['tenant', 'branding'],
    queryFn: () => api<Branding>('/tenant/branding'),
    retry: false,
  });

  /* La pantalla de login salta a /panel con una recarga completa. */
  useEffect(() => {
    if (window.location.pathname !== '/panel') return;
    if (getDemoSession()) {
      setAccessToken(getDemoSession());
      setAuthenticated(true);
    } else if (MOCK_ENABLED) {
      window.location.replace('/');
    }
  }, []);

  useEffect(() => {
    const color = branding.data?.colorPrimary;
    if (color) document.documentElement.style.setProperty('--brand-primary', color);
  }, [branding.data?.colorPrimary]);

  const theme = branding.data ?? FALLBACK_BRANDING;

  if (!authenticated) {
    return (
      <>
        {MOCK_ENABLED && <DemoBanner variant="login" />}
        <LoginScreen branding={theme} />
      </>
    );
  }

  const logout = () => {
    setAccessToken(null);
    setAuthenticated(false);
    window.history.replaceState({}, '', '/');
  };

  return (
    <>
      {MOCK_ENABLED && <DemoBanner variant="panel" />}

      <header className="sticky top-0 z-10 border-b border-rule bg-card/95 backdrop-blur">
        <div className="mx-auto flex max-w-[1400px] flex-wrap items-center justify-between gap-3 px-6 py-3">
          <p className="font-display text-[1.0625rem] font-extrabold tracking-tight">{theme.name}</p>

          <nav className="flex gap-2" aria-label="Secciones de la consola">
            <Tab label="Ingreso rápido" active={view === 'intake'} onClick={() => setView('intake')} />
            <Tab label="Tablero de bodega" active={view === 'board'} onClick={() => setView('board')} />
          </nav>

          <button
            type="button"
            onClick={logout}
            className="min-h-tap rounded px-3 font-display text-[0.75rem] uppercase tracking-[0.09em] text-slate hover:text-ink"
          >
            Salir
          </button>
        </div>
      </header>

      <main>{view === 'intake' ? <QuickReceive /> : <WarehouseBoard />}</main>

      <footer className="border-t border-rule px-6 py-8 text-center text-[0.8125rem] text-mute">
        Gerocargo Suite · consola operativa de agencia
      </footer>
    </>
  );
}

function Tab({ label, active, onClick }: { label: string; active: boolean; onClick: () => void }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-current={active ? 'page' : undefined}
      className={`min-h-tap rounded px-3 font-display text-[0.75rem] uppercase tracking-[0.09em] transition-colors ${
        active ? 'bg-ink text-paper' : 'border border-rule bg-card text-slate hover:border-ink'
      }`}
    >
      {label}
    </button>
  );
}

function DemoBanner({ variant }: { variant: 'login' | 'panel' }) {
  return (
    <div className="border-b border-kraft bg-kraft-soft px-6 py-2.5 text-center text-[0.8125rem] text-ink">
      <span className="eyebrow mr-2 text-kraft">Demostración</span>
      {variant === 'login' ? (
        <>
          Datos simulados, sin backend. Entra con cualquier correo válido y contraseña.
        </>
      ) : (
        <>
          Datos simulados. Escanea <span className="data">1Z99A5689962</span> para ver una asignación automática,{' '}
          <span className="data">1Z99A5689901</span> para un duplicado o cualquier otro código para un paquete sin dueño.
        </>
      )}
    </div>
  );
}
