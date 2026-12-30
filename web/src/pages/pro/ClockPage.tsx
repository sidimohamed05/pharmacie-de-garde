import { CircleCheck, CircleX, LoaderCircle, LogIn, LogOut, MapPinCheck, TriangleAlert, Users } from 'lucide-react'
import { useEffect, useState, type ReactNode } from 'react'
import { Link } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert, Button } from '../../components/Form'
import { Distance, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { clock, getOpenShift, isManagerRole, type ClockResult, type OpenShift } from '../../data'
import { useI18n } from '../../i18n/context'
import { openLocationSettings, saleFix } from '../../lib/location'
import { isNativeApp } from '../../lib/native'
import { saleDeviceToken } from '../../lib/saleDevice'
import { positionOf } from '../../lib/saleLocation'
import { proErrorMessage } from '../../pro/errors'
import { TeamTabs } from '../../pro/HubTabs'
import { ProPage } from '../../pro/ProPage'
import { useMembership, type Membership } from '../../pro/membership'

type Action = 'in' | 'out'
type Stage =
  | { kind: 'ready' }
  | { kind: 'sending' }
  | { kind: 'result'; result: ClockResult; at?: string; settings?: 'off' | 'denied' }
  | { kind: 'error'; message: string }

const linkClass = 'text-sm text-navy underline underline-offset-2'

function ResultView({
  action,
  result,
  at,
  onRetry,
  settings,
}: {
  action: Action
  result: ClockResult
  at?: string
  onRetry: () => void
  /** Android app: the location is off or refused, a way to the phone's settings. */
  settings?: 'off' | 'denied'
}) {
  const { t } = useI18n()
  const ok = result.result === 'ok'
  let text: ReactNode
  switch (result.result) {
    case 'ok':
      text =
        action === 'in' ? (
          <Template text={t.presence.result.checkedIn} values={{ time: at ? <TimeOfDay iso={at} /> : '' }} />
        ) : (
          <Template text={t.presence.result.checkedOut} values={{ time: at ? <TimeOfDay iso={at} /> : '' }} />
        )
      break
    case 'too_far':
      text = (
        <Template
          text={t.presence.result.tooFar}
          values={{
            distance: <Distance meters={result.distance_m ?? 0} />,
            radius: <Distance meters={result.radius_m ?? 0} />,
          }}
        />
      )
      break
    default:
      text = t.presence.result[result.result as Exclude<ClockResult['result'], 'ok' | 'too_far'>]
  }

  // Already in the wanted state: not a failure for the person.
  const neutral = result.result === 'already_checked_in' || result.result === 'not_checked_in'
  const Icon = ok ? CircleCheck : neutral ? CircleCheck : CircleX

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <p className={`inline-flex items-start gap-2 font-semibold ${ok || neutral ? 'text-teal-dark' : 'text-danger'}`}>
        <Icon size={20} aria-hidden="true" className="mt-0.5 shrink-0" />
        <span className="text-navy">{text}</span>
      </p>
      {ok && action === 'in' && <p className="text-sm text-slate">{t.presence.result.nowOpen}</p>}
      <div className="flex flex-wrap items-center gap-3">
        {!ok && !neutral && <Button onClick={onRetry}>{t.presence.retry}</Button>}
        {settings && isNativeApp && (
          <Button variant="secondary" onClick={() => void openLocationSettings(settings)}>
            {t.saleLocation.openSettings}
          </Button>
        )}
        <Link to="/pro" className={linkClass}>
          {t.presence.backToDashboard}
        </Link>
      </div>
    </section>
  )
}

function Flow({ membership, userId }: { membership: Membership; userId: string }) {
  const { t } = useI18n()
  const { pharmacy } = membership
  // undefined = loading, null = could not be read.
  const [action, setAction] = useState<Action | null | undefined>(undefined)
  const [stage, setStage] = useState<Stage>({ kind: 'ready' })
  const [load, setLoad] = useState(0)

  useEffect(() => {
    let active = true
    getOpenShift(membership.pharmacy_id, userId).then(
      (shift: OpenShift) => active && setAction(shift ? 'out' : 'in'),
      () => active && setAction(null),
    )
    return () => {
      active = false
    }
  }, [membership.pharmacy_id, userId, load])

  /** Arriving: one position reading, then the server decides. Leaving: no position, from anywhere. */
  const send = async (wanted: Action) => {
    setStage({ kind: 'sending' })
    const fix = wanted === 'in' ? await saleFix() : null
    let result: ClockResult
    try {
      result = await clock(wanted, membership.pharmacy_id, fix && positionOf(fix, Date.now()), fix && saleDeviceToken())
    } catch (error) {
      setStage({ kind: 'error', message: proErrorMessage(error, t) })
      return
    }
    const settings = result.result === 'location_required' && fix && !fix.ok && (fix.reason === 'off' || fix.reason === 'denied') ? fix.reason : undefined
    setStage({ kind: 'result', result, at: result.check_in_at ?? result.check_out_at, settings })
  }

  if (action === undefined) {
    return (
      <p className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }

  if (action === null) {
    return (
      <>
        <Alert kind="error">{t.pro.errors.unknown}</Alert>
        <div>
          <Button
            onClick={() => {
              setAction(undefined)
              setLoad((n) => n + 1)
            }}
          >
            {t.presence.retry}
          </Button>
        </div>
      </>
    )
  }

  const ActionIcon = action === 'in' ? LogIn : LogOut

  return (
    <>
      <h2 className="text-xl">{action === 'in' ? t.presence.checkIn : t.presence.checkOut}</h2>
      {pharmacy.demo_mode && (
        <p className="inline-flex items-center gap-2 text-sm text-warn-ink">
          <TriangleAlert size={16} aria-hidden="true" />
          <span className="text-navy">{t.presence.demoActive}</span>
        </p>
      )}
      {(stage.kind === 'ready' || stage.kind === 'error') && (
        <>
          {stage.kind === 'error' && <Alert kind="error">{stage.message}</Alert>}
          <p className="text-sm text-slate">{action === 'in' ? t.presence.locationHint : t.presence.leaveHint}</p>
          <Button onClick={() => void send(action)}>
            <ActionIcon size={18} aria-hidden="true" />
            {action === 'in' ? t.presence.checkIn : t.presence.checkOut}
          </Button>
          <Link to="/pro" className={`self-start ${linkClass}`}>
            {t.presence.cancel}
          </Link>
        </>
      )}
      {stage.kind === 'sending' && (
        <p className="inline-flex items-center gap-2 text-slate" role="status">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {action === 'in' ? t.presence.locating : t.presence.saving}
        </p>
      )}
      {stage.kind === 'result' && (
        <ResultView action={action} result={stage.result} at={stage.at} settings={stage.settings} onRetry={() => void send(action)} />
      )}
    </>
  )
}

/**
 * Clock in / out: one button; arriving is checked against the position on the server (072). Code-split.
 * For an owner or co-owner it is the first tab of « Team and attendance »; a worker sees it alone.
 */
export default function ClockPage() {
  const { t } = useI18n()
  const { user } = useAuth()
  const { membership, loading } = useMembership()
  const manager = membership?.status === 'active' && isManagerRole(membership.role)

  const content =
    loading || !user ? (
      <p className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    ) : !membership || membership.status !== 'active' ? (
      <>
        <p>{t.presence.notMember}</p>
        <Link to="/pro" className={`self-start ${linkClass}`}>
          {t.presence.backToDashboard}
        </Link>
      </>
    ) : (
      <Flow membership={membership} userId={user.id} />
    )

  if (!manager) {
    return (
      <ProPage title={t.presence.cardTitle} icon={MapPinCheck} width="narrow">
        {content}
      </ProPage>
    )
  }
  return (
    <ProPage title={t.proNav.teamHub} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={Users}>
      <TeamTabs />
      <div className="mx-auto flex w-full max-w-2xl flex-col gap-4">{content}</div>
    </ProPage>
  )
}
