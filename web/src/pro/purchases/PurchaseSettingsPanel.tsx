import { useEffect, useState } from 'react'
import { Alert } from '../../components/Form'
import { getPurchaseRights, setPurchaseSettings } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'

/** Owner / co-owner: may a worker approve a purchase invoice? (056) Saved at once. */
export function PurchaseSettingsPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tp = t.purchases
  const [allowed, setAllowed] = useState<boolean | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    getPurchaseRights(pharmacyId)
      .then((r) => active && setAllowed(r.worker_can_approve))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const toggle = async (next: boolean) => {
    setBusy(true)
    setError(null)
    try {
      await setPurchaseSettings(pharmacyId, next)
      setAllowed(next)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  return (
    <section className="flex flex-col gap-2 rounded-card border border-edge bg-white p-4">
      <h2 className="font-semibold">{tp.title}</h2>
      <label className="flex min-h-11 items-center gap-3 text-sm font-medium">
        <input
          type="checkbox"
          className="size-5 shrink-0 accent-navy"
          checked={allowed ?? false}
          disabled={allowed === null || busy}
          onChange={(e) => void toggle(e.target.checked)}
        />
        {tp.workerApprove}
      </label>
      <p className="text-sm text-slate">{tp.workerApproveHint}</p>
      {error && <Alert kind="error">{error}</Alert>}
    </section>
  )
}
