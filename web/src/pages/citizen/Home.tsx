import { useMemo, useState } from 'react'
import { useNavigate } from 'react-router'
import { Bot, Camera, CalendarCheck, Home as HomeIcon, Languages, Map as MapIcon, Plus, ScanBarcode, User, type LucideIcon } from 'lucide-react'
import { Link } from 'react-router'
import { BarcodeLookup } from '../../citizen/home/BarcodeLookup'
import { HomeSearch } from '../../citizen/home/HomeSearch'
import { InstallCard } from '../../citizen/InstallCard'
import { NearbyOpen, type NearbyRow } from '../../citizen/home/NearbyOpen'
import { SettingsSheet } from '../../citizen/home/SettingsSheet'
import { BottomNav } from '../../components/ui/BottomNav'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Button } from '../../components/ui/Button'
import { PharmacistLink } from '../../components/PharmacistLink'
import { useAuth } from '../../auth/context'
import { Card } from '../../components/ui/Card'
import { HeroAccent, HeroBrand, HeroHeader } from '../../components/ui/HeroHeader'
import { IconButton } from '../../components/ui/IconButton'
import type { Medicine } from '../../data'
import { useGeolocation } from '../../hooks/useGeolocation'
import { useLivePharmacies } from '../../hooks/useLivePharmacies'
import { matchesPlaceAndDuty, usePharmacyFilters } from '../../hooks/usePharmacyFilters'
import { useI18n } from '../../i18n/context'
import { distanceMeters } from '../../lib/geo'
import { unlockFeedback } from '../../sell/scan'
import { FEATURE_AI } from '../../lib/features'

const MAP_PATH = '/map'
const resultsPath = (m: Medicine) => `/m/${m.id}`

const NEARBY_LIMIT = 5 // « See all » shows every open pharmacy

type ShortcutProps = {
  icon: LucideIcon
  label: string
  to?: string
  onClick?: () => void
  tone: 'teal' | 'white' | 'lime'
  soonLabel?: string
}

function Shortcut({ icon: Icon, label, to, onClick, tone, soonLabel }: ShortcutProps) {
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
  const linkClass =
    'flex flex-col items-center gap-1.5 rounded-button text-navy focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal'
  if (onClick) {
    return (
      <button type="button" onClick={onClick} className={linkClass}>
        {inner}
      </button>
    )
  }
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
    <Link to={to} className={linkClass}>
      {inner}
    </Link>
  )
}

export function CitizenHome() {
  const { t } = useI18n()
  const { session } = useAuth()
  const navigate = useNavigate()
  const { pharmacies, statuses, error } = useLivePharmacies()
  const filters = usePharmacyFilters(pharmacies, statuses)
  const { quartier, openOnly, onDuty: dutyOnly } = filters
  const filtered = quartier !== null || dutyOnly || !openOnly
  const { geo, retry } = useGeolocation()
  const [scanOpen, setScanOpen] = useState(false)
  const [soonOpen, setSoonOpen] = useState(false)
  const [settingsOpen, setSettingsOpen] = useState(false)
  const [showAllOpen, setShowAllOpen] = useState(false)

  // « Open now » and « See all »: every open pharmacy, in the list below.
  const showAll = () => {
    setShowAllOpen(true)
    window.requestAnimationFrame(() => document.getElementById('nearby-title')?.scrollIntoView({ behavior: 'smooth', block: 'start' }))
  }

  const userPos = geo.state === 'ok' ? geo.pos : null

  const nearby: NearbyRow[] | null = useMemo(() => {
    if (!pharmacies) return null
    const rows = pharmacies
      .filter((p) => !openOnly || statuses.get(p.id)?.is_open)
      .filter((p) => matchesPlaceAndDuty({ quartier, onDuty: dutyOnly }, p, statuses.get(p.id)?.on_duty_today ?? false))
      .map((p) => ({
        pharmacy: p,
        open: statuses.get(p.id)?.is_open ?? false,
        onDuty: statuses.get(p.id)?.on_duty_today ?? false,
        distance: userPos && p.lat != null && p.lng != null ? distanceMeters(userPos, { lat: p.lat, lng: p.lng }) : null,
      }))
    rows.sort((a, b) =>
      userPos ? (a.distance ?? Infinity) - (b.distance ?? Infinity) : Number(b.open) - Number(a.open) || a.pharmacy.name.localeCompare(b.pharmacy.name),
    )
    return showAllOpen || filtered ? rows : rows.slice(0, NEARBY_LIMIT)
  }, [pharmacies, statuses, userPos, showAllOpen, openOnly, quartier, dutyOnly, filtered])

  const openScan = () => {
    unlockFeedback()
    setScanOpen(true)
  }

  const openMedicine = (m: Medicine) => {
    setScanOpen(false)
    navigate(resultsPath(m))
  }

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <div className="pb-bottom-nav mx-auto w-full max-w-[480px] md:pt-6">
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
            onSelect={openMedicine}
            onScan={openScan}
          />
        </Card>

        {/* Three shortcuts; the assistant (not ready) is a fourth behind VITE_FEATURE_AI. */}
        <nav aria-label={t.home.shortcutsLabel} className={`grid gap-2.5 px-4 pt-6 ${FEATURE_AI ? 'grid-cols-4' : 'grid-cols-3'}`}>
          <Shortcut icon={Plus} label={t.home.onDutyNow} onClick={showAll} tone="teal" />
          <Shortcut icon={MapIcon} label={t.home.map} to={MAP_PATH} tone="white" />
          <Shortcut icon={CalendarCheck} label={t.home.bookings} to="/r" tone="white" />
          {FEATURE_AI && <Shortcut icon={Bot} label={t.home.assistant} tone="lime" soonLabel={t.home.soon} />}
        </nav>

        <InstallCard className="mx-4 mt-6" />

        <div className="px-4 pt-6">
          <NearbyOpen
            rows={nearby}
            error={error}
            geo={geo}
            onRetryLocation={retry}
            showingAll={showAllOpen || filtered}
            filters={filters}
            onShowAll={showAll}
            mapHref={`${MAP_PATH}?all=1`}
          />
        </div>

        {/* The pharmacist door is at the bottom of « حسابي »; here only for a pharmacist already signed in. */}
        {session && (
          <p className="flex justify-center px-4 pt-6">
            <PharmacistLink />
          </p>
        )}
      </div>

      <BottomNav
        label={t.home.navLabel}
        soonLabel={t.home.soon}
        current="home"
        items={[
          { key: 'home', label: t.home.navHome, icon: HomeIcon, to: '/' },
          { key: 'map', label: t.home.navMap, icon: MapIcon, to: MAP_PATH },
          { key: 'bookings', label: t.home.navBookings, icon: CalendarCheck, to: '/r' },
          { key: 'account', label: t.home.navAccount, icon: User, to: '/account' },
        ]}
        action={
          FEATURE_AI
            ? { label: t.home.navPrescription, icon: Camera, onClick: () => setSoonOpen(true) }
            : { label: t.home.navScan, icon: ScanBarcode, onClick: openScan }
        }
      />

      <BottomSheet open={scanOpen} onClose={() => setScanOpen(false)} title={t.home.scanTitle}>
        {/* Mounted only while open: the camera stops when the sheet closes. */}
        {scanOpen && <BarcodeLookup onFound={openMedicine} />}
      </BottomSheet>

      {FEATURE_AI && (
        <BottomSheet open={soonOpen} onClose={() => setSoonOpen(false)} title={t.home.navPrescription}>
          <p className="text-[15px]">{t.home.prescriptionSoon}</p>
          <Button size="lg" variant="dark" fullWidth className="mt-5" onClick={() => setSoonOpen(false)}>
            {t.home.ok}
          </Button>
        </BottomSheet>
      )}

      <SettingsSheet open={settingsOpen} onClose={() => setSettingsOpen(false)} />
    </div>
  )
}
