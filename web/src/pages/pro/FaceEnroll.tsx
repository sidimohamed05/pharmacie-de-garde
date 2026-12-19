import { CircleCheck, LoaderCircle, ScanFace, ShieldCheck, Trash2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Link, useSearchParams } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { FaceCamera } from '../../face/FaceCamera'
import { FaceDebugPanel } from '../../face/FaceDebugPanel'
import { useFaceSession } from '../../face/useFaceSession'
import { useI18n } from '../../i18n/context'
import { supabase } from '../../lib/supabase'
import { proErrorMessage } from '../../pro/errors'
import { fetchFaceStatus, type FaceStatus } from '../../pro/presence'

type Step = 'status' | 'consent' | 'camera' | 'saving' | 'saved'

const linkClass = 'text-sm text-primary underline underline-offset-2'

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
        {view.error && <Button onClick={() => void start()}>{t.presence.retry}</Button>}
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

/** Face enrollment with explicit consent, and deletion of the face data. Code-split (loads Human). */
export default function FaceEnroll() {
  const { t } = useI18n()
  const [status, setStatus] = useState<FaceStatus | null>(null)
  const [step, setStep] = useState<Step>('status')
  const [consent, setConsent] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [deleting, setDeleting] = useState(false)
  const [deleted, setDeleted] = useState(false)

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

  const save = useCallback(
    async (embeddings: number[][]) => {
      setStep('saving')
      setError(null)
      const { error } = await supabase.rpc('enroll_face', { p_embeddings: embeddings, p_consent: true })
      if (error) {
        setError(proErrorMessage(error, t))
        setStep('consent')
        return
      }
      setStatus(await fetchFaceStatus())
      setStep('saved')
    },
    [t],
  )

  const remove = async () => {
    if (!window.confirm(t.presence.deleteConfirm)) return
    setDeleting(true)
    setError(null)
    const { error } = await supabase.rpc('delete_my_face')
    setDeleting(false)
    if (error) {
      setError(proErrorMessage(error, t))
      return
    }
    setDeleted(true)
    setStatus(await fetchFaceStatus())
    setConsent(false)
    setStep('consent')
  }

  return (
    <main className="mx-auto flex max-w-xl flex-col gap-4 px-4 py-6">
      <Link to="/pro" className={`self-start ${linkClass}`}>
        {t.presence.backToDashboard}
      </Link>
      <h1 className="inline-flex items-center gap-2 text-xl font-semibold">
        <ScanFace size={22} aria-hidden="true" className="text-primary" />
        {t.presence.enrollTitle}
      </h1>
      {error && <Alert kind="error">{error}</Alert>}
      {deleted && step === 'consent' && <Alert kind="success">{t.presence.deleted}</Alert>}

      {status === null ? (
        <p className="inline-flex items-center gap-2 text-fg-muted">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : step === 'status' ? (
        <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
          <p className="inline-flex items-center gap-2 font-medium text-open">
            <CircleCheck size={18} aria-hidden="true" />
            {t.presence.enrolled}
          </p>
          <p className="text-sm text-fg-muted">{t.presence.enrolledHint}</p>
          <div className="flex flex-wrap gap-2">
            <Button variant="secondary" onClick={() => setStep('consent')}>
              <ScanFace size={18} aria-hidden="true" />
              {t.presence.reenroll}
            </Button>
            <Button variant="secondary" onClick={remove} loading={deleting} loadingLabel={t.presence.deleting}>
              <Trash2 size={18} aria-hidden="true" />
              {t.presence.deleteMyFace}
            </Button>
          </div>
        </section>
      ) : step === 'consent' ? (
        <section className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-4">
          <h2 className="inline-flex items-center gap-2 font-semibold">
            <ShieldCheck size={20} aria-hidden="true" className="text-primary" />
            {t.presence.consentTitle}
          </h2>
          <ul className="flex list-disc flex-col gap-2 ps-5 text-sm">
            {t.presence.consentPoints.map((point) => (
              <li key={point}>{point}</li>
            ))}
          </ul>
          <label className="flex items-start gap-3 rounded-md border border-line p-3">
            <input
              type="checkbox"
              className="mt-0.5 size-5 shrink-0 accent-primary"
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
          <p className="text-sm text-fg-muted">{t.presence.enrollInstructions}</p>
          <Camera onDone={(e) => void save(e)} onCancel={() => setStep(status.enrolled ? 'status' : 'consent')} />
        </>
      ) : step === 'saving' ? (
        <p className="inline-flex items-center gap-2 text-fg-muted">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.presence.saving}
        </p>
      ) : (
        <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
          <p className="inline-flex items-center gap-2 font-semibold text-open">
            <CircleCheck size={20} aria-hidden="true" />
            {t.presence.savedTitle}
          </p>
          <p className="text-sm">{t.presence.savedText}</p>
          <div>
            <Link
              to="/pro"
              className="inline-flex h-11 items-center justify-center rounded-md bg-primary px-4 font-medium text-white hover:bg-primary/90"
            >
              {t.presence.backToDashboard}
            </Link>
          </div>
        </section>
      )}
    </main>
  )
}
