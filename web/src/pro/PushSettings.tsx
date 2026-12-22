import { BellOff, BellRing, CircleAlert, RefreshCw, Settings } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Button } from '../components/ui/Button'
import { useI18n } from '../i18n/context'
import { isNativeApp } from '../lib/native'
import { enablePush, lastPushError, onPushChange, openNotificationSettings, pushState, type PushState } from '../lib/push'

/**
 * « Notifications on this phone » (Android app only): the real state (permission + token saved for this
 * account), a button to enable or register again, the last error as Firebase or the server gave it,
 * and, when Android blocks them, a button to the app's notification settings.
 */
export function PushSettings() {
  const { t, lang } = useI18n()
  const [state, setState] = useState<PushState | null>(null)
  const [error, setError] = useState<string | null>(() => lastPushError())
  const [busy, setBusy] = useState(false)

  const refresh = useCallback(() => {
    pushState()
      .then((next) => {
        setState(next)
        setError(lastPushError())
      })
      .catch((reason: unknown) => setError(reason instanceof Error ? reason.message : String(reason)))
  }, [])

  useEffect(() => {
    if (!isNativeApp) return
    refresh()
    const stop = onPushChange(refresh)
    // Back from Android's settings: the permission may have changed.
    const onVisible = () => document.visibilityState === 'visible' && refresh()
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      stop()
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [refresh])

  if (!isNativeApp) return null

  const register = async () => {
    setBusy(true)
    await enablePush(lang, true).catch(() => undefined) // the reason is read back by refresh()
    setBusy(false)
    refresh()
  }

  const view = !state
    ? { icon: RefreshCw, label: t.push.checking, hint: '', tone: 'text-slate' }
    : state.kind === 'granted' && state.registered
      ? { icon: BellRing, label: t.push.stateOn, hint: t.push.stateOnHint, tone: 'text-teal-dark' }
      : state.kind === 'denied'
        ? { icon: BellOff, label: t.push.stateDenied, hint: t.push.stateDeniedHint, tone: 'text-danger' }
        : state.kind === 'unavailable'
          ? { icon: BellOff, label: t.push.stateUnavailable, hint: t.push.stateUnavailableHint, tone: 'text-slate' }
          : { icon: CircleAlert, label: t.push.stateOff, hint: t.push.stateOffHint, tone: 'text-navy' }
  const Icon = view.icon
  const registered = state?.kind === 'granted' && state.registered

  return (
    <section className="flex flex-col gap-3 rounded-card bg-white p-4" aria-live="polite">
      <h2 className="text-lg">{t.push.settingsTitle}</h2>
      <p className={`flex items-center gap-2 font-bold ${view.tone}`}>
        <Icon size={20} aria-hidden="true" className="shrink-0" />
        {view.label}
      </p>
      {view.hint && <p className="text-sm text-slate">{view.hint}</p>}
      {error && !registered && (
        <p className="text-sm text-danger">
          {t.push.lastError} <bdi dir="ltr" className="break-all font-mono text-xs">{error}</bdi>
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        {state?.kind === 'denied' && (
          <Button variant="dark" icon={Settings} onClick={() => void openNotificationSettings()}>
            {t.push.openSettings}
          </Button>
        )}
        {(state?.kind === 'prompt' || state?.kind === 'granted') && (
          <Button variant={registered ? 'soft' : 'dark'} icon={registered ? RefreshCw : BellRing} loading={busy} onClick={register}>
            {registered ? t.push.reregister : t.push.enable}
          </Button>
        )}
      </div>
    </section>
  )
}
