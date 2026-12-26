import { useEffect, useState, type FormEvent } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { parseAmount } from '../../lib/amount'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Num, Price } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { adminSetPricing, getPricingRules, recomputePrices, setPharmacyPricing, type PricingRulesData, type RecomputeResult } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { resetPricingRules } from '../pricingRules'
import { ROUNDING_MODES, type RoundingMode } from './rule'

const toRate = (text: string): number | null => {
  const s = text.trim().replace(',', '.')
  if (!/^\d{1,3}(\.\d{1,2})?$/.test(s)) return null
  const n = Number(s)
  return n >= 0 && n <= 500 ? n : null
}

/**
 * The margin rule (046, 061): threshold, both rates, rounding method. `pharmacyId` = the pharmacy's own values (owner /
 * co-owner; an empty field means « the general one »). `null` = the general rule (supervisor).
 */
export function PricingPanel({ pharmacyId }: { pharmacyId: string | null }) {
  return (
    <div className="flex flex-col gap-4">
      <RuleForm pharmacyId={pharmacyId} />
      {pharmacyId && <RecomputeBox pharmacyId={pharmacyId} />}
    </div>
  )
}

/**
 * Optional: the rule applied to the current prices of the items whose purchase price is known. A preview first (counts and
 * examples), then « recompute ». Changing the rule alone never changes a current price.
 */
function RecomputeBox({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tp = t.bgte.pricing
  const [result, setResult] = useState<RecomputeResult | null>(null)
  const [done, setDone] = useState<number | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  async function run(preview: boolean) {
    setBusy(true)
    setError(null)
    setDone(null)
    try {
      const r = await recomputePrices(pharmacyId, preview)
      if (preview) setResult(r)
      else {
        setResult(null)
        setDone(r.changed)
      }
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <div>
        <h2 className="font-semibold">{tp.recomputeTitle}</h2>
        <p className="text-sm text-slate">{tp.recomputeHint}</p>
      </div>
      {error && <Alert kind="error">{error}</Alert>}
      {done !== null && <Alert kind="success"><Template text={tp.recomputeDone} values={{ n: <Num value={done} /> }} /></Alert>}
      {result && (
        <div className="flex flex-col gap-2 text-sm">
          <p>
            <Template
              text={tp.recomputeResult}
              values={{ n: <Num value={result.changed} />, same: <Num value={result.unchanged} />, none: <Num value={result.no_cost} /> }}
            />
          </p>
          {result.sample.length > 0 && (
            <details>
              <summary className="cursor-pointer font-medium">{tp.recomputeExamples}</summary>
              <ul className="mt-2 flex flex-col gap-1">
                {result.sample.map((r) => (
                  <li key={r.medicine_id} className="flex flex-wrap justify-between gap-2">
                    <bdi>{r.name}</bdi>
                    <span className="tabular-nums">
                      {r.old === null ? '—' : <Price value={r.old} />} → <Price value={r.new} />
                    </span>
                  </li>
                ))}
              </ul>
            </details>
          )}
        </div>
      )}
      <div className="flex flex-wrap gap-2">
        <Button type="button" variant="secondary" loading={busy && !result} disabled={busy} onClick={() => void run(true)}>
          {tp.recomputePreview}
        </Button>
        {result && result.changed > 0 && (
          <Button type="button" loading={busy} onClick={() => void run(false)}>
            {tp.recomputeApply}
          </Button>
        )}
        {result && result.changed === 0 && <p className="self-center text-sm text-slate">{tp.recomputeNothing}</p>}
      </div>
    </section>
  )
}

function RuleForm({ pharmacyId }: { pharmacyId: string | null }) {
  const { t } = useI18n()
  const tp = t.bgte.pricing
  const [rules, setRules] = useState<PricingRulesData | null>(null)
  const [threshold, setThreshold] = useState('')
  const [low, setLow] = useState('')
  const [high, setHigh] = useState('')
  /** '' = the general method (pharmacy form only). */
  const [rounding, setRounding] = useState<RoundingMode | ''>('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)

  const show = (r: PricingRulesData) => {
    setRules(r)
    // A pharmacy field is empty while it follows the general value.
    const own = <T,>(value: T, general: T): T | '' => (pharmacyId && value === general ? '' : value)
    setThreshold(String(own(r.threshold, r.default_threshold)))
    setRounding(own(r.rounding_mode, r.default_rounding_mode))
    setLow(String(own(r.low_rate, r.default_low_rate)))
    setHigh(String(own(r.high_rate, r.default_high_rate)))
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
    const thresholdN = parseAmount(threshold)
    const badThreshold = threshold.trim() !== '' && !(thresholdN !== null && thresholdN > 0)
    if (pharmacyId) {
      if ((low.trim() !== '' && lowN === null) || (high.trim() !== '' && highN === null) || badThreshold) return setError(tp.invalid)
      void run(() =>
        setPharmacyPricing(pharmacyId, {
          lowRate: low.trim() === '' ? null : lowN,
          highRate: high.trim() === '' ? null : highN,
          threshold: threshold.trim() === '' ? null : thresholdN,
          rounding: rounding || null,
        }),
      )
      return
    }
    if (lowN === null || highN === null || thresholdN === null || !(thresholdN > 0) || !rounding) return setError(tp.invalid)
    void run(() => adminSetPricing({ threshold: thresholdN, lowRate: lowN, highRate: highN, rounding }))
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
              threshold: <Num value={rules.default_threshold} />,
              rounding: tp.roundings[rules.default_rounding_mode],
            }}
          />
        </p>
      )}
      <TextField
        label={tp.threshold}
        inputMode="decimal"
        dir="ltr"
        value={threshold}
        placeholder={pharmacyId && rules ? String(rules.default_threshold) : undefined}
        onChange={(e) => setThreshold(e.target.value)}
        hint={<AmountEcho text={threshold} />}
      />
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
      <label className="flex flex-col gap-1.5 text-sm font-medium">
        {tp.rounding}
        <select
          value={rounding}
          onChange={(e) => setRounding(e.target.value as RoundingMode | '')}
          className="h-11 w-full rounded-control border border-edge bg-white px-3 font-normal text-navy"
        >
          {pharmacyId && rules && (
            <option value="">
              {tp.general}: {tp.roundings[rules.default_rounding_mode]}
            </option>
          )}
          {ROUNDING_MODES.map((mode) => (
            <option key={mode} value={mode}>
              {tp.roundings[mode]}
            </option>
          ))}
        </select>
      </label>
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
            onClick={() => void run(() => setPharmacyPricing(pharmacyId, { lowRate: null, highRate: null, threshold: null, rounding: null }))}
          >
            {tp.reset}
          </Button>
        )}
      </div>
    </Form>
  )
}
