import { useMemo, useState } from 'react'
import { useNavigate } from 'react-router'
import { Bot, Camera, CalendarCheck, Home as HomeIcon, Languages, Map as MapIcon, Plus, User, type LucideIcon } from 'lucide-react'
import { Link } from 'react-router'
import { BarcodeLookup } from '../../citizen/home/BarcodeLookup'
import { HomeSearch } from '../../citizen/home/HomeSearch'
import { NearbyOpen, type NearbyRow } from '../../citizen/home/NearbyOpen'
import { SettingsSheet } from '../../citizen/home/SettingsSheet'
import { BottomNav } from '../../components/ui/BottomNav'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Button } from '../../components/ui/Button'
import { Card } from '../../components/ui/Card'
import { HeroAccent, HeroBrand, HeroHeader } from '../../components/ui/HeroHeader'
import { IconButton } from '../../components/ui/IconButton'
import type { Medicine } from '../../data'
import { useGeolocation } from '../../hooks/useGeolocation'
import { useLivePharmacies } from '../../hooks/useLivePharmacies'
import { useMedicineCatalog } from '../../hooks/useMedicineCatalog'
import { useI18n } from '../../i18n/context'
import { distanceMeters } from '../../lib/geo'
import { unlockFeedback } from '../../sell/scan'

/** Until the v2 map and result screens exist, these open the v1 screen. */
const MAP_PATH = '/citizen-old'
const OPEN_NOW_PATH = '/citizen-old?open=1'
const resultsPath = (m: Medicine) => `/citizen-old?m=${m.id}`

const NEARBY_LIMIT = 5

function Shortcut({ icon: Icon, label, to, tone, soonLabel }: { icon: LucideIcon; label: string; to?: string; tone: 'teal' | 'white' | 'lime'; soonLabel?: string }) {
  const tile = {
    teal: 'bg-teal text-white',
    white: 'border border-edge bg-white text-navy',
    lime: 'bg-lime text-navy',
  }[tone]
  const inner = (
    <>
      <span className={`relative flex size-14.5 items-center justify-center rounded-button ${tile}`}>
        <Icon size={24} strokeWidth={2} aria-hidden="true" />
      </span>
      <span className="text-center text-xs leading-tight font-semibold">{label}</span>
    </>
  )
  if (!to) {
    // Not available yet: not a link, dimmed, with a « soon » mark.
    return (
      <div aria-disabled="true" className="relative flex flex-col items-center">
        <span className="flex flex-col items-center gap-1.5 opacity-55">{inner}</span>
        <span className="absolute -top-2 rounded-full bg-navy px-2 text-[10px] leading-5 font-bold text-lime">{soonLabel}</span>
      </div>
    )
  }
  return (
    <Link to={to} className="flex flex-col items-center gap-1.5 rounded-button text-navy focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal">
      {inner}
    </Link>
  )
}

export function CitizenHomeV2() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const catalog = useMedicineCatalog()
  const { pharmacies, statuses, error } = useLivePharmacies()
  const { geo, retry } = useGeolocation()
  const [scanOpen, setScanOpen] = useState(false)
  const [soonOpen, setSoonOpen] = useState(false)
  const [settingsOpen, setSettingsOpen] = useState(false)

  const userPos = geo.state === 'ok' ? geo.pos : null

  const nearby: NearbyRow[] | null = useMemo(() => {
    if (!pharmacies) return null
    const rows = pharmacies
      .filter((p) => statuses.get(p.id)?.is_open)
      .map((p) => ({
        pharmacy: p,
        onDuty: statuses.get(p.id)?.on_duty_today ?? false,
        distance: userPos && p.lat != null && p.lng != null ? distanceMeters(userPos, { lat: p.lat, lng: p.lng }) : null,
      }))
    rows.sort((a, b) =>
      userPos ? (a.distance ?? Infinity) - (b.distance ?? Infinity) : a.pharmacy.name.localeCompare(b.pharmacy.name),
    )
    return rows.slice(0, NEARBY_LIMIT)
  }, [pharmacies, statuses, userPos])

  const openMedicine = (m: Medicine) => {
    setScanOpen(false)
    navigate(resultsPath(m))
  }

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <div className="mx-auto w-full max-w-[480px] pb-32 md:pt-6">
        <HeroHeader
          overlap
          className="md:rounded-hero"
          start={<HeroBrand name={t.appName} place={t.home.place} />}
          end={<IconButton variant="onDark" icon={Languages} label={t.home.settings} onClick={() => setSettingsOpen(true)} />}
          title={
            <>
              {t.home.heroTitle}
              <br />
              <HeroAccent>{t.home.heroAccent}</HeroAccent>
            </>
          }
        />

        <Card elevated padding="sm" className="relative z-20 mx-4 -mt-16">
          <HomeSearch
            catalog={catalog}
            onSelect={openMedicine}
            onScan={() => {
              unlockFeedback()
              setScanOpen(true)
            }}
          />
        </Card>

        <nav aria-label={t.home.shortcutsLabel} className="grid grid-cols-4 gap-2.5 px-4 pt-6">
          <Shortcut icon={Plus} label={t.home.onDutyNow} to={OPEN_NOW_PATH} tone="teal" />
          <Shortcut icon={MapIcon} label={t.home.map} to={MAP_PATH} tone="white" />
          <Shortcut icon={CalendarCheck} label={t.home.bookings} tone="white" soonLabel={t.home.soon} />
          <Shortcut icon={Bot} label={t.home.assistant} tone="lime" soonLabel={t.home.soon} />
        </nav>

        <div className="px-4 pt-6">
          <NearbyOpen rows={nearby} error={error} geo={geo} onRetryLocation={retry} allHref={OPEN_NOW_PATH} />
        </div>
      </div>

      <BottomNav
        label={t.home.navLabel}
        soonLabel={t.home.soon}
        current="home"
        items={[
          { key: 'home', label: t.home.navHome, icon: HomeIcon, to: '/citizen' },
          { key: 'map', label: t.home.navMap, icon: MapIcon, to: MAP_PATH },
          { key: 'bookings', label: t.home.navBookings, icon: CalendarCheck, soon: true },
          { key: 'account', label: t.home.navAccount, icon: User, soon: true },
        ]}
        action={{ label: t.home.navPrescription, icon: Camera, onClick: () => setSoonOpen(true) }}
      />

      <BottomSheet open={scanOpen} onClose={() => setScanOpen(false)} title={t.home.scanTitle}>
        {/* Mounted only while open: the camera stops when the sheet closes. */}
        {scanOpen && <BarcodeLookup onFound={openMedicine} />}
      </BottomSheet>

      <BottomSheet open={soonOpen} onClose={() => setSoonOpen(false)} title={t.home.navPrescription}>
        <p className="text-[15px]">{t.home.prescriptionSoon}</p>
        <Button size="lg" variant="dark" fullWidth className="mt-5" onClick={() => setSoonOpen(false)}>
          {t.home.ok}
        </Button>
      </BottomSheet>

      <SettingsSheet open={settingsOpen} onClose={() => setSettingsOpen(false)} />
    </div>
  )
}
