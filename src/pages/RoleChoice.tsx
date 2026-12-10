import { BriefcaseMedical, CircleCheck, Search, type LucideIcon } from 'lucide-react'
import { Navigate, useLocation, useNavigate } from 'react-router'
import { Logo } from '../components/Logo'
import { BackdropMap } from '../components/map/BackdropMap'
import { Plural } from '../components/Template'
import { useI18n } from '../i18n/context'
import { getRole, homePathFor, setRole, type Role } from '../lib/role'
import { useOpenCount } from '../lib/useOpenCount'

function RoleCard({
  icon: Icon,
  title,
  text,
  note,
  onClick,
}: {
  icon: LucideIcon
  title: string
  text: string
  note: string
  onClick: () => void
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="flex w-full items-start gap-4 rounded-lg border border-line bg-surface p-5 text-start hover:border-accent hover:bg-accent-soft focus-visible:outline-2 focus-visible:outline-primary"
    >
      <span className="flex size-11 shrink-0 items-center justify-center rounded-md border border-line bg-accent-soft">
        <Icon size={22} strokeWidth={2} aria-hidden="true" className="text-primary" />
      </span>
      <span className="flex flex-col gap-1">
        <span className="text-lg font-semibold">{title}</span>
        <span className="text-fg">{text}</span>
        <span className="text-sm text-fg-muted">{note}</span>
      </span>
    </button>
  )
}

export function RoleChoice() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const { pathname } = useLocation()
  const openCount = useOpenCount()

  // "/" sends returning visitors straight home; "/welcome" always shows the choice.
  const saved = getRole()
  if (pathname === '/' && saved) return <Navigate to={homePathFor(saved)} replace />

  const choose = (role: Role) => {
    setRole(role)
    navigate(homePathFor(role))
  }

  return (
    // isolate: the background map (-z-10) stays inside this page, under the white surfaces.
    <div className="relative isolate min-h-[calc(100dvh-3.5rem-1px)]">
      <BackdropMap />
      <main className="mx-auto flex max-w-3xl flex-col gap-4 px-4 py-8">
        <div className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-5">
          <div className="flex items-center gap-3">
            <Logo size={56} />
            <div className="flex flex-col">
              <span className="text-2xl font-semibold text-primary">{t.appName}</span>
              <h1 className="text-lg font-semibold">{t.role.tagline}</h1>
            </div>
          </div>
          {openCount !== null && openCount > 0 && (
            <p className="inline-flex items-center gap-1.5 text-sm font-medium text-open" aria-live="polite">
              <CircleCheck size={16} aria-hidden="true" />
              <Plural n={openCount} forms={t.role.openNow} />
            </p>
          )}
        </div>
        <div className="grid gap-3 md:grid-cols-2">
          <RoleCard
            icon={Search}
            title={t.role.citizenTitle}
            text={t.role.citizenText}
            note={t.role.citizenNote}
            onClick={() => choose('citizen')}
          />
          <RoleCard
            icon={BriefcaseMedical}
            title={t.role.pharmacistTitle}
            text={t.role.pharmacistText}
            note={t.role.pharmacistNote}
            onClick={() => choose('pharmacist')}
          />
        </div>
      </main>
    </div>
  )
}
