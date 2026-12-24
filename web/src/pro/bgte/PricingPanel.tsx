import { useEffect, useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { adminSetPricing, getPricingRules, setPharmacyPricing, type PricingRulesData } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { resetPricingRules } from '../pricingRules'

const toRate = (text: string): number | null => {
  const s = text.trim().replace(',', '.')
  if (!/^\d{1,3}(\.\d{1,2})?$/.test(s)) return null
  const n = Number(s)
  return n >= 0 && n <= 500 ? n : null
}

/**
 * The margin rule (046). `pharmacyId` = the pharmacy's own rates (owner / co-owner; an empty field means « the general
 * rate »). `null` = the general rule (supervisor): threshold, both rates and the rounding step.
 */
export function PricingPanel({ pharmacyId }: { pharmacyId: string | null }) {
  const { t } = useI18n()
  const tp = t.bgte.pricing
  const [rules, setRules] = useState<PricingRulesData | null>(null)
  const [threshold, setThreshold] = useState('')
  const [low, setLow] = useState('')
  const [high, setHigh] = useState('')
  const [rounding, setRounding] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)

  const show = (r: PricingRulesData) => {
    setRules(r)
    setThreshold(String(r.threshold))
    setRounding(String(r.rounding))
    // A pharmacy field is empty while it follows the general rate.
    setLow(pharmacyId && r.low_rate === r.default_low_rate && !r.custom ? '' : String(r.low_rate))
    setHigh(pharmacyId && r.high_rate === r.default_high_rate && !r.custom ? '' : String(r.high_rate))
  }
  useEffect(() => {
    let live = true
    getPricingRules(pharmacyId)
      .then((r) => live && show(r))
      .catch((e) => live && setError(proErrorMessage(e, t)))
    return () => {
      live = false
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [pharmacyId])

  async function run(action: () => Promise<PricingRulesData>) {
    setBusy(true)
    setError(null)
    setSaved(false)
    try {
      const r = await action()
      resetPricingRules()
      show(r)
      setSaved(true)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  function submit(event: FormEvent) {
    event.preventDefault()
    const lowN = toRate(low)
    const highN = toRate(high)
    if (pharmacyId) {
      if ((low.trim() !== '' && lowN === null) || (high.trim() !== '' && highN === null)) return setError(tp.invalid)
      void run(() => setPharmacyPricing(pharmacyId, low.trim() === '' ? null : lowN, high.trim() === '' ? null : highN))
      return
    }
    const thresholdN = Number(threshold.replace(',', '.'))
    const roundingN = Number(rounding.replace(',', '.'))
    if (lowN === null || highN === null || !(thresholdN > 0) || !(roundingN >= 0)) return setError(tp.invalid)
    void run(() =>
      adminSetPricing({
        threshold: thresholdN,
        lowRate: lowN,
        highRate: highN,
        rounding: roundingN,
      }),
    )
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <div>
        <h2 className="font-semibold">{pharmacyId ? tp.title : tp.globalTitle}</h2>
        <p className="text-sm text-slate">{tp.hint}</p>
      </div>
      {pharmacyId && rules && (
        <p className="text-sm text-slate">
          <Template
            text={tp.defaultNote}
            values={{
              low: <Num value={rules.default_low_rate} />,
              high: <Num value={rules.default_high_rate} />,
              threshold: <Num value={rules.threshold} />,
            }}
          />
        </p>
      )}
      {!pharmacyId && (
        <TextField label={tp.threshold} inputMode="decimal" dir="ltr" value={threshold} onChange={(e) => setThreshold(e.target.value)} />
      )}
      <div className="grid grid-cols-2 gap-3">
        <TextField
          label={tp.low}
          inputMode="decimal"
          dir="ltr"
          value={low}
          placeholder={pharmacyId && rules ? String(rules.default_low_rate) : undefined}
          onChange={(e) => setLow(e.target.value)}
        />
        <TextField
          label={tp.high}
          inputMode="decimal"
          dir="ltr"
          value={high}
          placeholder={pharmacyId && rules ? String(rules.default_high_rate) : undefined}
          onChange={(e) => setHigh(e.target.value)}
        />
      </div>
      {!pharmacyId && (
        <TextField label={tp.rounding} inputMode="decimal" dir="ltr" value={rounding} onChange={(e) => setRounding(e.target.value)} />
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {saved && <Alert kind="success">{tp.saved}</Alert>}
      <div className="flex flex-wrap gap-2">
        <Button type="submit" loading={busy} disabled={!rules}>
          {tp.save}
        </Button>
        {pharmacyId && rules?.custom && (
          <Button
            type="button"
            variant="secondary"
            disabled={busy}
            onClick={() => void run(() => setPharmacyPricing(pharmacyId, null, null))}
          >
            {tp.reset}
          </Button>
        )}
      </div>
    </Form>
  )
}
