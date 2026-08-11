import type { Config } from 'tailwindcss';

export default {
  content: ['./index.html', './src/**/*.{ts,tsx}'],
  theme: {
    extend: {
      colors: {
        ink: 'var(--ink)',
        graphite: 'var(--graphite)',
        slate: 'var(--slate)',
        mute: 'var(--mute)',
        paper: 'var(--paper)',
        card: 'var(--card)',
        rule: 'var(--rule)',
        hangar: { DEFAULT: 'var(--hangar)', soft: 'var(--hangar-soft)' },
        stamp: { DEFAULT: 'var(--stamp)', soft: 'var(--stamp-soft)' },
        manifest: { DEFAULT: 'var(--manifest)', soft: 'var(--manifest-soft)' },
        kraft: { DEFAULT: 'var(--kraft)', soft: 'var(--kraft-soft)' },
        brand: 'var(--brand-primary)',
      },
      fontFamily: {
        display: 'var(--font-display)',
        body: 'var(--font-body)',
        data: 'var(--font-data)',
      },
      fontSize: {
        eyebrow: ['0.6875rem', { lineHeight: '1', letterSpacing: '0.16em' }],
        figure: ['var(--step-5)', { lineHeight: '0.95', letterSpacing: '-0.03em' }],
      },
      borderRadius: { DEFAULT: 'var(--radius)', lg: 'var(--radius-lg)' },
      boxShadow: { card: 'var(--shadow-card)' },
      minHeight: { tap: 'var(--tap)' },
    },
  },
  plugins: [],
} satisfies Config;
