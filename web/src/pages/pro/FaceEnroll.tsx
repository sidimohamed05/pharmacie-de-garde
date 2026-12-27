import { CircleCheck, LoaderCircle, Monitor, ScanFace, ShieldCheck, Smartphone, Trash2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Link, useSearchParams } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert, Button } from '../../components/Form'
import { DateText, Num, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { FaceCamera } from '../../face/FaceCamera'
import { FaceDebugPanel } from '../../face/FaceDebugPanel'
import { useFaceSession } from '../../face/useFaceSession'
import { useI18n } from '../../i18n/context'
import { deleteMyFace, deleteMyFaceDevice, enrollFace, type FaceDevice } from '../../data'
import { proErrorMessage } from '../../pro/errors'
import { faceDeviceId, faceDeviceKind, hasThisDevice, markFaceDevicesSeen } from '../../pro/faceDevice'
import { ProPage } from '../../pro/ProPage'
import { fetchFaceStatus, type FaceStatus } from '../../pro/presence'

type Step = 'status' | 'consent' | 'camera' | 'saving' | 'saved'

const linkClass = 'text-sm text-navy underline underline-offset-2'

function Camera({ onDone, onCancel }: { onDone: (embeddings: number[][]) => void; onCancel: () => void }) {
  const { t } = useI18n()
  const { videoRef, canvasRef, view, start, cancel } = useFaceSession('enroll', onDone)
  const [params] = useSearchParams()

  useEffect(() => {
    void start()
  }, [start])

  return (
    <section className="flex flex-col gap-3">
      <FaceCamera videoRef={videoRef} canvasRef={canvasRef} view={view} />
      {params.get('debug') === '1' && <FaceDebugPanel debug={view.debug} />}
      {view.error && (
        <Alert kind="error">{view.error === 'camera' ? t.presence.cameraError : t.presence.modelsError}</Alert>
      )}
      <div className="flex flex-wrap gap-2">
        {(view.error || view.slow) && <Button onClick={() => void start()}>{t.presence.retry}</Button>}
        <Button
          variant="secondary"
          onClick={() => {
            cancel()
            onCancel()
          }}
        >
          {t.presence.cancel}
        </Button>
      </div>
    </section>
  )
}

const DEVICE_ICON = { phone: Smartphone, computer: Monitor }

/** One enrolled device: kind, date, "this device" tag, delete. */
function DeviceRow({ device, busy, disabled, onRemove }: { device: FaceDevice; busy: boolean; disabled: boolean; onRemove: () => void }) {
  const { t } = useI18n()
  const texts = t.presence.devices
  const Icon = device.kind ? DEVICE_ICON[device.kind] : ScanFace
  const name = device.kind ? texts[device.kind] : texts.old
  return (
    <li className="flex items-center gap-3 rounded-control border border-edge p-3">
      <span className="flex size-11 shrink-0 items-center justify-center rounded-control bg-teal-soft text-teal-dark">
        <Icon size={22} aria-hidden="true" />
      </span>
      <div className="min-w-0 flex-1">
        <p className="flex flex-wrap items-center gap-2 font-semibold">
          {name}
          {device.device_id === faceDeviceId() && (
            <span className="inline-flex items-center gap-1 rounded-full bg-lime px-2 py-0.5 text-xs font-bold">
              <CircleCheck size={13} aria-hidden="true" />
              {texts.thisDevice}
            </span>
          )}
        </p>
        <p className="text-sm text-slate">
          <Template
            text={texts.enrolledAt}
            values={{ date: <DateText day={device.enrolled_at.slice(0, 10)} />, time: <TimeOfDay iso={device.enrolled_at} /> }}
          />
        </p>
        {device.device_id === null && <p className="text-xs text-slate">{texts.oldHint}</p>}
      </div>
      <button
        type="button"
        onClick={onRemove}
        disabled={disabled}
        aria-label={`${texts.remove} · ${name}`}
        title={texts.remove}
        className="flex size-11 shrink-0 items-center justify-center rounded-control text-danger hover:bg-danger-soft disabled:opacity-50"
      >
        {busy ? (
          <LoaderCircle size={20} aria-hidden="true" className="motion-safe:animate-spin" />
        ) : (
          <Trash2 size={20} aria-hidden="true" />
        )}
      </button>
    </li>
  )
}

/** Face enrollment with explicit consent, and deletion of the face data. Code-split (loads Human). */
export default function FaceEnroll() {
  const { t } = useI18n()
  const { user } = useAuth()
  const userId = user?.id
  const [status, setStatus] = useState<FaceStatus | null>(null)
  const [step, setStep] = useState<Step>('status')
  const [consent, setConsent] = useState(false)
  const [error, setError] = useState<string | null>(null)
  // What is being deleted: 'all', or one device (its row index).
  const [deleting, setDeleting] = useState<'all' | number | null>(null)
  const [deleted, setDeleted] = useState<'all' | 'device' | null>(null)

  useEffect(() => {
    let active = true
    fetchFaceStatus().then((s) => {
      if (!active) return
      setStatus(s)
      if (s && !s.enrolled) setStep('consent')
    })
    return () => {
      active = false
    }
  }, [])

  // The list is on screen: no "new device" alert for what the user can see here.
  useEffect(() => {
    if (userId && status) markFaceDevicesSeen(userId, status.devices)
  }, [userId, status])

  const save = useCallback(
    async (embeddings: number[][]) => {
      setStep('saving')
      setError(null)
      setDeleted(null)
      try {
        await enrollFace(embeddings, { id: faceDeviceId(), kind: faceDeviceKind() })
      } catch (error) {
        setError(proErrorMessage(error, t))
        setStep('consent')
        return
      }
      const fresh = await fetchFaceStatus()
      if (fresh) setStatus(fresh)
      setStep('saved')
    },
    [t],
  )

  /** Deletes one device (`index` in the list) or everything. */
  const remove = async (target: 'all' | number) => {
    if (!status) return
    const texts = t.presence.devices
    const last = status.devices.length === 1
    const kind = target === 'all' ? null : status.devices[target].kind
    const question =
      target === 'all'
        ? t.presence.deleteConfirm
        : last
          ? texts.removeLastConfirm
          : texts.removeConfirm.replace('{device}', kind ? texts[kind] : texts.old)
    if (!window.confirm(question)) return
    setDeleting(target)
    setDeleted(null)
    setError(null)
    try {
      if (target === 'all') await deleteMyFace()
      else await deleteMyFaceDevice(status.devices[target].device_id)
    } catch (error) {
      setDeleting(null)
      setError(proErrorMessage(error, t))
      return
    }
    const fresh = await fetchFaceStatus()
    const left = target === 'all' ? [] : status.devices.filter((_, i) => i !== target)
    const next = fresh ?? { ...status, devices: left, enrolled: left.length > 0 }
    setStatus(next)
    setDeleting(null)
    setDeleted(next.enrolled ? 'device' : 'all')
    if (!next.enrolled) {
      setConsent(false)
      setStep('consent')
    }
  }

  const onThisDevice = !!status && hasThisDevice(status.devices)
  const full = !!status && !onThisDevice && status.devices.length >= status.max_devices
  const maxValue = { max: <Num value={status?.max_devices ?? 0} /> }

  return (
    <ProPage title={t.presence.enrollTitle} icon={ScanFace}
      back="/pro/settings"
      trail={[
        { label: t.proNav.home, to: '/pro' },
        { label: t.proNav.settings, to: '/pro/settings' },
      ]}
      width="narrow"
    >
      {error && <Alert kind="error">{error}</Alert>}
      {deleted === 'all' && step === 'consent' && <Alert kind="success">{t.presence.deleted}</Alert>}
      {deleted === 'device' && step === 'status' && <Alert kind="success">{t.presence.devices.removed}</Alert>}

      {status === null ? (
        <p className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : step === 'status' ? (
        <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
          <p className="inline-flex items-center gap-2 font-medium text-teal-dark">
            <CircleCheck size={18} aria-hidden="true" />
            {t.presence.enrolled}
          </p>
          <p className="text-sm text-slate">{t.presence.enrolledHint}</p>
          <h2 className="mt-2 font-semibold">{t.presence.devices.title}</h2>
          <p className="text-sm text-slate">
            <Template text={t.presence.devices.hint} values={maxValue} />
          </p>
          <ul className="flex flex-col gap-2">
            {status.devices.map((d, i) => (
              <DeviceRow
                key={d.device_id ?? 'old'}
                device={d}
                busy={deleting === i}
                disabled={deleting !== null}
                onRemove={() => void remove(i)}
              />
            ))}
          </ul>
          {full && (
            <Alert kind="info">
              <Template text={t.presence.devices.full} values={maxValue} />
            </Alert>
          )}
          <div className="flex flex-wrap gap-2">
            <Button
              variant={onThisDevice ? 'secondary' : 'primary'}
              disabled={full || deleting !== null}
              onClick={() => {
                setDeleted(null)
                setStep('consent')
              }}
            >
              <ScanFace size={18} aria-hidden="true" />
              {onThisDevice ? t.presence.reenroll : t.presence.devices.add}
            </Button>
            <Button
              variant="secondary"
              disabled={deleting !== null}
              onClick={() => void remove('all')}
              loading={deleting === 'all'}
              loadingLabel={t.presence.deleting}
            >
              <Trash2 size={18} aria-hidden="true" />
              {t.presence.deleteMyFace}
            </Button>
          </div>
        </section>
      ) : step === 'consent' ? (
        <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
          <h2 className="inline-flex items-center gap-2 font-semibold">
            <ShieldCheck size={20} aria-hidden="true" className="text-navy" />
            {t.presence.consentTitle}
          </h2>
          <ul className="flex list-disc flex-col gap-2 ps-5 text-sm">
            {t.presence.consentPoints.map((point) => (
              <li key={point}>{point}</li>
            ))}
          </ul>
          {status.enrolled && (
            <Alert kind="info">{onThisDevice ? t.presence.devices.replaceThis : t.presence.devices.keepOthers}</Alert>
          )}
          <label className="flex items-start gap-3 rounded-control border border-edge p-3">
            <input
              type="checkbox"
              className="mt-0.5 size-5 shrink-0 accent-navy"
              checked={consent}
              onChange={(e) => setConsent(e.target.checked)}
            />
            <span className="text-sm font-medium">{t.presence.consentCheckbox}</span>
          </label>
          <div className="flex flex-wrap items-center gap-3">
            <Button disabled={!consent} onClick={() => setStep('camera')}>
              <ScanFace size={18} aria-hidden="true" />
              {t.presence.startEnroll}
            </Button>
            {status.enrolled && (
              <button type="button" className={linkClass} onClick={() => setStep('status')}>
                {t.presence.cancel}
              </button>
            )}
          </div>
        </section>
      ) : step === 'camera' ? (
        <>
          <p className="text-sm text-slate">{t.presence.enrollInstructions}</p>
          <Camera onDone={(e) => void save(e)} onCancel={() => setStep(status.enrolled ? 'status' : 'consent')} />
        </>
      ) : step === 'saving' ? (
        <p className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.presence.saving}
        </p>
      ) : (
        <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
          <p className="inline-flex items-center gap-2 font-semibold text-teal-dark">
            <CircleCheck size={20} aria-hidden="true" />
            {t.presence.savedTitle}
          </p>
          <p className="text-sm">{t.presence.savedText}</p>
          <div>
            <Link
              to="/pro"
              className="inline-flex h-11 items-center justify-center rounded-control bg-navy px-4 font-medium text-white hover:bg-navy/90"
            >
              {t.presence.backToDashboard}
            </Link>
          </div>
        </section>
      )}
    </ProPage>
  )
}
