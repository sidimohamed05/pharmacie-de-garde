import { useState, type ReactNode } from 'react'
import {
  Bell,
  Camera,
  CalendarCheck,
  ChevronLeft,
  ChevronRight,
  Home,
  Map,
  Navigation,
  Phone as PhoneIcon,
  Pill,
  ScanBarcode,
  Search,
  User,
} from 'lucide-react'
import { useSearchParams } from 'react-router'
import { Ltr, Num } from '../components/Numbers'
import { BottomNav } from '../components/ui/BottomNav'
import { BottomSheet, SheetSurface } from '../components/ui/BottomSheet'
import { Button, type ButtonVariant } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { Chip, Tag } from '../components/ui/Chip'
import { HeroAccent, HeroBrand, HeroHeader } from '../components/ui/HeroHeader'
import { IconButton, type IconButtonVariant } from '../components/ui/IconButton'
import { StatusBadge, type Status } from '../components/ui/StatusBadge'
import { useI18n } from '../i18n/context'

const COLOR_TOKENS = [
  'navy',
  'navy-deep',
  'teal',
  'teal-dark',
  'teal-soft',
  'leaf',
  'lime',
  'mist',
  'slate',
  'edge',
  'on-navy',
  'on-navy-muted',
  'warn-soft',
  'warn-ink',
  'danger',
  'danger-soft',
] as const

const BUTTON_VARIANTS: ButtonVariant[] = ['primary', 'dark', 'soft', 'ghost', 'danger']
const ICON_VARIANTS: IconButtonVariant[] = ['soft', 'neutral', 'surface', 'dark']
const STATUSES: Status[] = ['available', 'low', 'out', 'open', 'closed']

// Reads the live CSS variable values, so the swatches follow index.css.
function readColors(): Record<string, string> {
  const style = getComputedStyle(document.documentElement)
  return Object.fromEntries(COLOR_TOKENS.map((n) => [n, style.getPropertyValue(`--color-${n}`).trim()]))
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="flex flex-col gap-3">
      <h2 className="font-display text-lg font-extrabold">{title}</h2>
      {children}
    </section>
  )
}

/** 390 px wide frame, like the mockups. */
function Phone({ children, className = '' }: { children: ReactNode; className?: string }) {
  return (
    <div className={`relative mx-auto w-full max-w-[390px] overflow-hidden rounded-[32px] border border-edge bg-mist ${className}`}>
      {children}
    </div>
  )
}

function DistanceTile({ km, highlight }: { km: number; highlight?: boolean }) {
  const { t } = useI18n()
  return (
    <div
      className={`flex size-13 shrink-0 flex-col items-center justify-center rounded-2xl font-display text-base leading-none font-extrabold ${highlight ? 'bg-navy text-lime' : 'bg-mist text-navy'}`}
    >
      <Num value={km} options={{ maximumFractionDigits: 1 }} />
      <span className={`mt-1 text-[10px] font-bold ${highlight ? 'text-on-navy' : 'text-slate'}`}>{t.units.kilometer}</span>
    </div>
  )
}

export default function UiKit() {
  const { t, lang } = useI18n()
  const d = t.uiDemo
  const [colors] = useState(readColors)
  const [category, setCategory] = useState(0)
  const [sheetOpen, setSheetOpen] = useState(false)
  const [params] = useSearchParams()
  const BackIcon = lang === 'ar' ? ChevronRight : ChevronLeft

  return (
    <main className="min-h-dvh bg-mist font-ui text-navy">
      <div className="mx-auto flex max-w-3xl flex-col gap-10 px-4 py-6">
        <header>
          <h1 className="font-display text-[26px] font-extrabold">{d.title}</h1>
          <p className="text-sm text-slate">{d.intro}</p>
        </header>

        <Section title={d.colors}>
          <ul className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            {COLOR_TOKENS.map((name) => (
              <li key={name} className="flex items-center gap-2 rounded-card bg-white p-2.5">
                <span className="size-10 shrink-0 rounded-control border border-edge" style={{ backgroundColor: `var(--color-${name})` }} />
                <span className="flex min-w-0 flex-col">
                  <code dir="ltr" className="truncate text-xs font-semibold">{name}</code>
                  <code dir="ltr" className="text-xs text-slate uppercase">{colors[name]}</code>
                </span>
              </li>
            ))}
          </ul>
        </Section>

        <Section title={d.typography}>
          <Card className="flex flex-col gap-2">
            <p className="font-display text-[30px] leading-tight font-extrabold">{d.h1Sample}</p>
            <p className="font-display text-xl font-extrabold">{d.h2Sample}</p>
            <p className="text-base">{d.bodySample}</p>
            <p className="text-[13px] text-slate">{d.smallSample}</p>
            <p dir="ltr" className="text-start text-sm font-semibold">Doliprane 1000 · Amoxicilline 500</p>
          </Card>
        </Section>

        <Section title={d.buttons}>
          <Card className="flex flex-col gap-4">
            {BUTTON_VARIANTS.map((v) => (
              <div key={v} className="flex flex-wrap items-center gap-3">
                <code dir="ltr" className="w-16 text-xs text-slate">{v}</code>
                <Button variant={v} icon={Search}>{d.medium}</Button>
                <Button variant={v} size="lg" icon={CalendarCheck}>{d.large}</Button>
                <Button variant={v} loading>{d.loading}</Button>
                <Button variant={v} disabled>{d.disabled}</Button>
              </div>
            ))}
            <Button size="lg" icon={CalendarCheck} fullWidth>{d.reserve}</Button>
            <Button size="lg" variant="dark" icon={Search} fullWidth>{d.searchAll}</Button>
          </Card>
        </Section>

        <Section title={d.iconButtons}>
          <Card className="flex flex-wrap items-center gap-3">
            {ICON_VARIANTS.map((v) => (
              <IconButton key={v} variant={v} icon={v === 'dark' ? ScanBarcode : v === 'soft' ? Navigation : PhoneIcon} label={v === 'dark' ? d.scan : v === 'soft' ? d.directions : d.call} />
            ))}
            <IconButton variant="surface" icon={Bell} label={d.notifications} dot />
            <IconButton variant="neutral" icon={PhoneIcon} label={d.call} disabled />
          </Card>
          <div className="flex items-center gap-3 rounded-card bg-navy p-4">
            <span className="text-sm text-on-navy">{d.onNavy}</span>
            <IconButton variant="onDark" icon={Bell} label={d.notifications} dot />
            <IconButton variant="onDark" icon={BackIcon} label={d.back} />
          </div>
        </Section>

        <Section title={d.chips}>
          <Card className="flex flex-col gap-4">
            <div className="flex flex-wrap gap-2">
              {d.categories.map((c, i) => (
                <Chip key={c} selected={category === i} onClick={() => setCategory(i)}>
                  {c}
                </Chip>
              ))}
            </div>
            <div className="flex flex-wrap gap-2">
              <Tag tone="highlight">{d.nearest}</Tag>
              <Tag>
                {d.price} <Num value={120} /> {t.units.currency}
              </Tag>
              <Tag>
                {d.until} <Ltr>08:00</Ltr>
              </Tag>
              <Tag tone="soft" icon={Map}>{d.showMap}</Tag>
            </div>
          </Card>
        </Section>

        <Section title={d.statuses}>
          <Card className="flex flex-col gap-4">
            <div className="flex flex-wrap items-center gap-2">
              <span className="w-20 text-xs text-slate">{d.pill}</span>
              {STATUSES.map((s) => <StatusBadge key={s} status={s} />)}
            </div>
            <div className="flex flex-wrap items-center gap-4">
              <span className="w-20 text-xs text-slate">{d.inline}</span>
              {STATUSES.map((s) => <StatusBadge key={s} status={s} variant="inline" />)}
            </div>
            <div className="flex flex-wrap items-center gap-4">
              <StatusBadge status="open" variant="inline" detail={<><Num value={3} /> {d.present}</>} />
              <StatusBadge status="open" detail={<>{d.until} <Ltr>08:00</Ltr></>} />
            </div>
          </Card>
        </Section>

        <Section title={d.cards}>
          <div className="grid gap-3 sm:grid-cols-3">
            <Card><p className="font-semibold">{d.plainCard}</p></Card>
            <Card selected><p className="font-semibold">{d.selectedCard}</p></Card>
            <Card elevated><p className="font-semibold">{d.elevatedCard}</p></Card>
          </div>
          <h3 className="text-sm font-semibold text-slate">{d.pharmacyRow}</h3>
          <div className="flex flex-col gap-2.5">
            <Card padding="sm" className="flex items-center gap-3">
              <DistanceTile km={0.8} highlight />
              <div className="min-w-0 flex-1">
                <div className="truncate text-[15px] font-semibold">{d.pharmacyName}</div>
                <div className="mt-1"><StatusBadge status="open" variant="inline" detail={<><Num value={3} /> {d.present}</>} /></div>
              </div>
              <IconButton variant="soft" icon={Navigation} label={`${d.directions} — ${d.pharmacyName}`} />
            </Card>
            <Card padding="sm" className="flex items-center gap-3">
              <DistanceTile km={2.1} />
              <div className="min-w-0 flex-1">
                <div className="truncate text-[15px] font-semibold">{d.pharmacyName2}</div>
                <div className="mt-1"><StatusBadge status="closed" variant="inline" /></div>
              </div>
              <IconButton variant="soft" icon={Navigation} label={`${d.directions} — ${d.pharmacyName2}`} />
            </Card>
          </div>
        </Section>

        <Section title={d.hero}>
          <Phone>
            <HeroHeader
              overlap
              start={<HeroBrand name={t.appName} place={d.place} />}
              end={<IconButton variant="onDark" icon={Bell} label={d.notifications} dot />}
              title={<>{d.heroTitle}<br /><HeroAccent>{d.heroAccent}</HeroAccent></>}
            />
            <Card elevated padding="sm" className="relative mx-4 -mt-16 mb-5">
              <label htmlFor="uikit-q" className="sr-only">{d.searchLabel}</label>
              <div className="flex h-13 items-center gap-2.5 rounded-2xl bg-mist ps-3.5 pe-1.5">
                <Search size={20} strokeWidth={2.4} className="shrink-0 text-teal" aria-hidden="true" />
                <input id="uikit-q" placeholder={d.searchPlaceholder} className="h-full min-w-0 flex-1 bg-transparent text-[15px] font-medium outline-none placeholder:text-slate" />
                <IconButton variant="dark" icon={ScanBarcode} label={d.scan} />
              </div>
              <div className="mt-3 flex gap-2 overflow-x-auto">
                {d.categories.map((c, i) => (
                  <Chip key={c} selected={category === i} onClick={() => setCategory(i)}>{c}</Chip>
                ))}
              </div>
            </Card>
          </Phone>
          <Phone>
            <HeroHeader
              start={<IconButton variant="onDark" icon={BackIcon} label={d.back} />}
              end={<Button variant="ghost" icon={Bell} className="border border-white/20 bg-white/8 text-white hover:bg-white/15">{d.alertMe}</Button>}
            >
              <div className="mt-5 flex items-center gap-3.5">
                <div className="flex size-16 shrink-0 items-center justify-center rounded-[20px] bg-lime text-navy">
                  <Pill size={30} strokeWidth={2} aria-hidden="true" />
                </div>
                <div className="min-w-0">
                  <p dir="ltr" className="text-start font-display text-[26px] leading-tight font-extrabold">Doliprane 1000</p>
                  <p className="text-[13px] text-on-navy">{d.medicineSubtitle}</p>
                </div>
              </div>
            </HeroHeader>
          </Phone>
        </Section>

        <Section title={d.sheet}>
          <div>
            <Button variant="dark" onClick={() => setSheetOpen(true)}>{d.openSheet}</Button>
          </div>
          <BottomSheet open={sheetOpen} onClose={() => setSheetOpen(false)} title={d.sheetTitle}>
            <div className="flex flex-col gap-3">
              <p className="text-sm text-slate">{d.sheetText}</p>
              <div className="flex flex-wrap gap-2">
                <StatusBadge status="available" />
                <StatusBadge status="low" />
              </div>
              <Button size="lg" variant="dark" icon={Search} fullWidth onClick={() => setSheetOpen(false)}>{d.searchAll}</Button>
            </div>
          </BottomSheet>
          <h3 className="text-sm font-semibold text-slate">{d.staticSheet}</h3>
          <Phone className="flex h-72 flex-col justify-end bg-navy-deep">
            <SheetSurface>
              <p className="font-display text-xl font-extrabold">{d.sheetTitle}</p>
              <p className="mt-1 text-sm text-slate">{d.sheetText}</p>
            </SheetSurface>
          </Phone>
        </Section>

        <Section title={d.nav}>
          <p className="text-sm text-slate">{d.navHint}</p>
          <Phone className="h-56">
            <BottomNav
              placement="absolute"
              label={d.navLabel}
              current={params.get('tab') ?? 'home'}
              items={[
                { key: 'home', label: d.navHome, icon: Home, to: '/dev/ui?tab=home' },
                { key: 'map', label: d.navMap, icon: Map, to: '/dev/ui?tab=map' },
                { key: 'bookings', label: d.navBookings, icon: CalendarCheck, to: '/dev/ui?tab=bookings' },
                { key: 'account', label: d.navAccount, icon: User, to: '/dev/ui?tab=account' },
              ]}
              action={{ label: d.navAction, icon: Camera, onClick: () => setSheetOpen(true) }}
            />
          </Phone>
        </Section>
      </div>
    </main>
  )
}
