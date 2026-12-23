import { CircleCheck, CircleX, LoaderCircle, LocateFixed, ScanFace, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { Link, useSearchParams } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert, Button } from '../../components/Form'
import { Distance, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { FaceCamera } from '../../face/FaceCamera'
import { FaceDebugPanel } from '../../face/FaceDebugPanel'
import { useFaceSession } from '../../face/useFaceSession'
import { useI18n } from '../../i18n/context'
import { distanceMeters, type LatLng } from '../../lib/geo'
import { clock } from '../../data'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'
import { hasThisDevice } from '../../pro/faceDevice'
import { useMembership, type Membership } from '../../pro/membership'
import { fetchFaceStatus, fetchOpenShift, getPosition, type ClockResult, type PositionResult, type FaceStatus, type OpenShift } from '../../pro/presence'

type Action = 'in' | 'out'
type Stage =
  | { kind: 'locating' }
  | { kind: 'camera'; pos: LatLng | null }
  | { kind: 'sending' }
  | { kind: 'result'; result: ClockResult; at?: string }
  | { kind: 'error'; message: string }

const primaryLinkClass =
  'inline-flex h-11 items-center justify-center rounded-control bg-navy px-4 font-medium text-white hover:bg-navy/90'
const linkClass = 'text-sm text-navy underline underline-offset-2'

function VerifyCamera({ onDone }: { onDone: (embedding: number[]) => void }) {
  const { t } = useI18n()
  const { videoRef, canvasRef, view, start } = useFaceSession('verify', (list) => onDone(list[0]))
  const [params] = useSearchParams()
  useEffect(() => {
    void start()
  }, [start])
  return (
    <div className="flex flex-col gap-3">
      <FaceCamera videoRef={videoRef} canvasRef={canvasRef} view={view} />
      {params.get('debug') === '1' && <FaceDebugPanel debug={view.debug} />}
      {view.error && (
        <>
          <Alert kind="error">{view.error === 'camera' ? t.presence.cameraError : t.presence.modelsError}</Alert>
          <div>
            <Button onClick={() => void start()}>{t.presence.retry}</Button>
          </div>
        </>
      )}
    </div>
  )
}

function ResultView({
  action,
  result,
  at,
  offerDevice = false,
  onRetry,
}: {
  action: Action
  result: ClockResult
  at?: string
  /** This device has no face references yet: suggest adding it when the face is not recognised. */
  offerDevice?: boolean
  onRetry: () => void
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

  const suggestDevice = offerDevice && result.result === 'face_mismatch'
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
      {suggestDevice && <p className="text-sm text-slate">{t.presence.devices.mismatchHint}</p>}
      <div className="flex flex-wrap items-center gap-3">
        {!ok && !neutral && result.result !== 'no_face_enrolled' && <Button onClick={onRetry}>{t.presence.retry}</Button>}
        {suggestDevice && (
          <Link to="/pro/face" className={primaryLinkClass}>
            {t.presence.devices.add}
          </Link>
        )}
        {result.result === 'no_face_enrolled' && (
          <Link to="/pro/face" className={primaryLinkClass}>
            {t.presence.enrollNow}
          </Link>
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
  const [shift, setShift] = useState<OpenShift | undefined>(undefined)
  const [face, setFace] = useState<FaceStatus | null | undefined>(undefined)
  const [stage, setStage] = useState<Stage>({ kind: 'locating' })
  // The action is fixed when the page opens (the state changes once the call succeeds).
  const [fixedAction, setFixedAction] = useState<Action | null>(null)

  useEffect(() => {
    let active = true
    Promise.all([fetchOpenShift(membership.pharmacy_id, userId), fetchFaceStatus()]).then(([s, f]) => {
      if (!active) return
      setFixedAction((a) => a ?? (s ? 'out' : 'in'))
      setShift(s)
      setFace(f)
    })
    return () => {
      active = false
    }
  }, [membership.pharmacy_id, userId])

  // Primitive deps: a refreshed membership object must not restart the flow mid-camera.
  const { demo_mode: demo, lat: pLat, lng: pLng, checkin_radius_m: radius } = pharmacy

  // Applied once the GPS answers (no synchronous setState when started from an effect).
  const applyFix = useCallback((fix: PositionResult) => {
    if (!fix.ok) {
      if (demo) {
        setStage({ kind: 'camera', pos: null })
        return
      }
      setStage({ kind: 'result', result: { result: 'location_required' } })
      return
    }
    // Early hint only (the server computes the real distance): no need to look at the camera if too far.
    if (!demo && pLat != null && pLng != null) {
      const d = Math.round(distanceMeters(fix.pos, { lat: pLat, lng: pLng }))
      if (d > radius) {
        setStage({ kind: 'result', result: { result: 'too_far', distance_m: d, radius_m: radius } })
        return
      }
    }
    setStage({ kind: 'camera', pos: fix.pos })
  }, [demo, pLat, pLng, radius])

  const retry = () => {
    setStage({ kind: 'locating' })
    void getPosition().then(applyFix)
  }

  const ready = shift !== undefined && face !== undefined
  const action: Action = fixedAction ?? 'in'
  const enrolled = face?.enrolled ?? false
  useEffect(() => {
    if (ready && enrolled) void getPosition().then(applyFix)
  }, [ready, enrolled, applyFix])

  const send = async (embedding: number[], pos: LatLng | null) => {
    setStage({ kind: 'sending' })
    let result: ClockResult
    try {
      result = await clock(action, embedding, pos, membership.pharmacy_id)
    } catch (error) {
      setStage({ kind: 'error', message: proErrorMessage(error, t) })
      return
    }
    setStage({ kind: 'result', result, at: result.check_in_at ?? result.check_out_at })
  }

  if (!ready) {
    return (
      <p className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }

  if (!enrolled) {
    return <ResultView action={action} result={{ result: 'no_face_enrolled' }} onRetry={() => undefined} />
  }

  return (
    <>
      <h2 className="text-xl">{action === 'in' ? t.presence.checkIn : t.presence.checkOut}</h2>
      {pharmacy.demo_mode && (
        <p className="inline-flex items-center gap-2 text-sm text-warn-ink">
          <TriangleAlert size={16} aria-hidden="true" />
          <span className="text-navy">{t.presence.demoActive}</span>
        </p>
      )}
      {stage.kind === 'locating' && (
        <p className="inline-flex items-center gap-2 text-slate">
          <LocateFixed size={18} aria-hidden="true" className="text-navy motion-safe:animate-pulse" />
          {t.presence.locating}
        </p>
      )}
      {stage.kind === 'camera' && (
        <>
          <p className="text-sm text-slate">{t.presence.verifyInstructions}</p>
          <VerifyCamera onDone={(e) => void send(e, stage.pos)} />
          <Link to="/pro" className={`self-start ${linkClass}`}>
            {t.presence.cancel}
          </Link>
        </>
      )}
      {stage.kind === 'sending' && (
        <p className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.presence.verifying}
        </p>
      )}
      {stage.kind === 'error' && (
        <>
          <Alert kind="error">{stage.message}</Alert>
          <div>
            <Button onClick={retry}>{t.presence.retry}</Button>
          </div>
        </>
      )}
      {stage.kind === 'result' && (
        <ResultView
          action={action}
          result={stage.result}
          at={stage.at}
          offerDevice={!!face && !hasThisDevice(face.devices)}
          onRetry={retry}
        />
      )}
    </>
  )
}

/** Clock in / out: location → one liveness challenge → 1:1 face check on the server. Code-split. */
export default function ClockPage() {
  const { t } = useI18n()
  const { user } = useAuth()
  const { membership, loading } = useMembership()

  return (
    <ProPage title={t.presence.cardTitle} icon={ScanFace} width="narrow">
      {loading || !user ? (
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
      )}
    </ProPage>
  )
}
