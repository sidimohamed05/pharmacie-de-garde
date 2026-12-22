import { BellRing } from 'lucide-react'
import { useEffect, useState } from 'react'
import { useI18n } from '../i18n/context'
import { enablePush, lastPushError, pushAvailable, pushPermission } from '../lib/push'
import { readStorage, writeStorage } from '../lib/storage'

const LATER_KEY = 'dawai-push-later'
const LATER_DAYS = 7

/**
 * Gentle request for notifications (Android app only). Nothing is asked by itself: a card explains
 * why, Android's question comes only after « enable ». Already allowed: the device is registered
 * silently (new account, new token). Refused, or « later » less than 7 days ago: nothing shown.
 * Any failure is kept and shown in /pro/settings (« Notifications on this phone »).
 */
export function PushPrompt({ text, className = '' }: { text: string; className?: string }) {
  const { t, lang } = useI18n()
  const [show, setShow] = useState(false)
  const [busy, setBusy] = useState(false)
  const [failure, setFailure] = useState<string | null>(null)

  useEffect(() => {
    if (!pushAvailable) return
    let active = true
    void pushPermission()
      .then((permission) => {
        if (!active) return
        if (permission === 'granted') return void enablePush(lang, false).catch(() => undefined) // reason kept for /pro/settings
        const later = Number(readStorage(LATER_KEY) ?? 0)
        setShow(permission === 'prompt' && Date.now() - later > LATER_DAYS * 86_400_000)
      })
      .catch((error: unknown) => console.warn('[push]', error))
    return () => {
      active = false
    }
  }, [lang])

  if (!show) return null
  return (
    <section role="status" className={`flex flex-col gap-3 rounded-card bg-lime/30 p-4 text-navy ${className}`}>
      <p className="flex items-start gap-2.5 text-sm font-semibold">
        <BellRing size={20} aria-hidden="true" className="shrink-0" />
        {text}
      </p>
      {failure && (
        <p className="text-sm font-semibold text-danger">
          {t.push.failed} <bdi dir="ltr" className="break-all font-mono text-xs">{failure}</bdi>
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        <button
          type="button"
          disabled={busy}
          onClick={async () => {
            setBusy(true)
            setFailure(null)
            try {
              await enablePush(lang, true)
            } catch {
              // allowed, but this phone could not be registered: stay, with the real reason
              setBusy(false)
              setFailure(lastPushError() ?? '?')
              return
            }
            setBusy(false)
            setShow(false) // allowed: done; refused: Android will not ask again, the card would be useless
          }}
          className="inline-flex h-11 items-center rounded-control bg-navy px-4 text-sm font-bold text-white disabled:opacity-60"
        >
          {t.push.enable}
        </button>
        <button
          type="button"
          onClick={() => {
            writeStorage(LATER_KEY, String(Date.now()))
            setShow(false)
          }}
          className="inline-flex h-11 items-center rounded-control border border-navy/30 px-4 text-sm font-bold hover:bg-navy/10"
        >
          {t.push.later}
        </button>
      </div>
    </section>
  )
}
