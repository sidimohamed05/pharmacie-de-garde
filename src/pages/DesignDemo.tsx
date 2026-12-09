import { useState, type ReactNode } from 'react'
import { LanguageSwitcher } from '../components/LanguageSwitcher'
import { Distance, Money, Phone, TimeRange } from '../components/Numbers'
import { StatusBadge } from '../components/StatusBadge'
import { useI18n } from '../i18n/context'

const TOKENS = ['bg', 'surface', 'line', 'fg', 'fg-muted', 'primary', 'accent', 'accent-soft', 'open', 'closed', 'warning'] as const

// Reads the live CSS variable values, so the swatches follow index.css.
function readTokenValues(): Record<string, string> {
  const style = getComputedStyle(document.documentElement)
  return Object.fromEntries(TOKENS.map((name) => [name, style.getPropertyValue(`--color-${name}`).trim()]))
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="rounded-lg border border-line bg-surface p-4">
      <h2 className="mb-3 text-sm font-semibold text-fg-muted">{title}</h2>
      {children}
    </section>
  )
}

export function DesignDemo() {
  const { t } = useI18n()
  const [tokens] = useState(readTokenValues)

  return (
    <main className="mx-auto flex max-w-2xl flex-col gap-4 p-4">
      <header className="flex items-center justify-between gap-3">
        <div>
          <p className="text-lg font-semibold text-primary">{t.appName}</p>
          <h1 className="text-sm text-fg-muted">{t.demo.title}</h1>
        </div>
        <LanguageSwitcher />
      </header>

      <Section title={t.demo.colors}>
        <ul className="grid grid-cols-3 gap-3 sm:grid-cols-5">
          {TOKENS.map((name) => (
            <li key={name} className="flex flex-col gap-1">
              <span
                className="h-10 rounded-md border border-line"
                style={{ backgroundColor: `var(--color-${name})` }}
              />
              <code dir="ltr" className="text-xs text-fg">{name}</code>
              <code dir="ltr" className="text-xs text-fg-muted uppercase">{tokens[name]}</code>
            </li>
          ))}
        </ul>
      </Section>

      <Section title={t.demo.typography}>
        <div className="flex flex-col gap-3">
          <p lang="ar" dir="rtl" className="leading-relaxed">
            صيدلية الشفاء، تفرغ زينة. مفتوحة الليلة حتى الثامنة صباحاً، والباراسيتامول متوفر.
          </p>
          <p lang="fr" dir="ltr" className="leading-relaxed">
            Pharmacie Ech-Chifa, Tevragh Zeina. Ouverte cette nuit jusqu'à 8 h, paracétamol disponible.
          </p>
        </div>
      </Section>

      <Section title={t.demo.numbers}>
        <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
          <dt className="text-fg-muted">{t.demo.distance}</dt>
          <dd className="flex flex-wrap gap-x-4">
            <Distance meters={85} />
            <Distance meters={340} />
            <Distance meters={1340} />
          </dd>
          <dt className="text-fg-muted">{t.demo.phone}</dt>
          <dd>
            <Phone value="22456789" />
          </dd>
          <dt className="text-fg-muted">{t.demo.hours}</dt>
          <dd>
            <TimeRange from="08:00" to="20:00" />
          </dd>
        </dl>
        <h3 className="mt-3 border-t border-line pt-3 text-sm text-fg-muted">{t.demo.money}</h3>
        <ul className="mt-1 text-sm">
          {[111.11, 999.99, 1018.5].map((n) => (
            <li key={n} className="text-end">
              <Money value={n} />
            </li>
          ))}
        </ul>
      </Section>

      <Section title={t.demo.statuses}>
        <div className="flex flex-wrap gap-x-6 gap-y-2">
          <StatusBadge status="openNow" />
          <StatusBadge status="closed" />
          <StatusBadge status="unavailable" />
        </div>
      </Section>
    </main>
  )
}
