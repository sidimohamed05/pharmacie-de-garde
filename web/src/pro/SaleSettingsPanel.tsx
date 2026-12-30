import { Save } from 'lucide-react'
import { useEffect, useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { getSaleSettings, setCreditSettings, setReturnSettings, setSaleSettings, type SalePaymentMethod } from '../data'
import { useI18n } from '../i18n/context'
import { methodName } from './cart/methodName'
import { proErrorMessage } from './errors'

type Row = SalePaymentMethod & { code_text: string }

/** Owner / co-owner: what a worker may do with prices, the accepted payment methods and their merchant codes (050). */
export function SaleSettingsPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t, lang } = useI18n()
  const ts = t.saleSettings
  const [rows, setRows] = useState<Row[] | null>(null)
  const [canEdit, setCanEdit] = useState(false)
  // undefined: the database does not know credit sales.
  const [canCredit, setCanCredit] = useState<boolean>()
  const [max, setMax] = useState('0')
  // undefined: the database does not know returns (067).
  const [canReturn, setCanReturn] = useState<boolean>()
  const [hours, setHours] = useState('24')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)

  useEffect(() => {
    let active = true
    getSaleSettings(pharmacyId).then(
      (s) => {
        if (!active) return
        setRows(s.methods.filter((m) => m.code !== 'credit').map((m) => ({ ...m, code_text: m.merchant_code ?? '' })))
        setCanCredit(s.worker_can_credit)
        setCanReturn(s.worker_can_return)
        setHours(String(s.worker_return_hours ?? 24))
        setCanEdit(s.worker_can_edit_price)
        setMax(String(s.worker_max_discount))
      },
      (e: unknown) => active && setError(proErrorMessage(e, t)),
    )
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const percent = Number(max)
  const valid = max !== '' && Number.isFinite(percent) && percent >= 0 && percent <= 100 && (!canReturn || (Number(hours) >= 1 && Number(hours) <= 720))
  const change = (code: string, patch: Partial<Row>) => {
    setSaved(false)
    setRows((list) => list?.map((r) => (r.code === code ? { ...r, ...patch } : r)) ?? null)
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!rows || !valid) return
    setBusy(true)
    setError(null)
    setSaved(false)
    try {
      await setSaleSettings(pharmacyId, {
        workerCanEdit: canEdit,
        workerMax: percent,
        methods: rows.map((r) => ({ code: r.code, enabled: r.enabled, merchant_code: r.code_text.trim() })),
      })
      if (canCredit !== undefined) await setCreditSettings(pharmacyId, canCredit)
      if (canReturn !== undefined) await setReturnSettings(pharmacyId, canReturn, Math.min(720, Math.max(1, Number(hours) || 24)))
      setSaved(true)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <h2 className="font-semibold">{ts.title}</h2>
      {rows && (
        <>
          <label className="flex min-h-11 items-center gap-3 text-sm font-medium">
            <input
              type="checkbox"
              className="size-5 accent-navy"
              checked={canEdit}
              onChange={(e) => {
                setCanEdit(e.target.checked)
                setSaved(false)
              }}
            />
            {ts.workerEdit}
          </label>
          {canEdit && (
            <TextField
              label={ts.workerMax}
              inputMode="decimal"
              dir="ltr"
              value={max}
              onChange={(e) => {
                setMax(e.target.value.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/[٫,]/g, '.').replace(/[^\d.]/g, '').slice(0, 6))
                setSaved(false)
              }}
            />
          )}
          {canCredit !== undefined && (
            <label className="flex min-h-11 items-center gap-3 text-sm font-medium">
              <input
                type="checkbox"
                className="size-5 accent-navy"
                checked={canCredit}
                onChange={(e) => {
                  setCanCredit(e.target.checked)
                  setSaved(false)
                }}
              />
              {t.parties.workerCredit}
            </label>
          )}
          {canReturn !== undefined && (
            <>
              <label className="flex min-h-11 items-center gap-3 text-sm font-medium">
                <input
                  type="checkbox"
                  className="size-5 accent-navy"
                  checked={canReturn}
                  onChange={(e) => {
                    setCanReturn(e.target.checked)
                    setSaved(false)
                  }}
                />
                {t.returns.settingsWorker}
              </label>
              {canReturn && (
                <TextField
                  label={t.returns.settingsHours}
                  inputMode="numeric"
                  dir="ltr"
                  value={hours}
                  onChange={(e) => {
                    setHours(e.target.value.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/\D/g, '').slice(0, 3))
                    setSaved(false)
                  }}
                />
              )}
            </>
          )}
          <fieldset className="flex flex-col gap-2">
            <legend className="mb-1 text-sm font-semibold">{ts.methods}</legend>
            {rows.map((r) => (
              <div key={r.code} className="flex flex-col gap-2 rounded-control border border-edge p-3">
                <label className="flex min-h-11 items-center gap-3 font-semibold">
                  <input type="checkbox" className="size-5 accent-navy" checked={r.enabled} disabled={r.code === 'cash'} onChange={(e) => change(r.code, { enabled: e.target.checked })} />
                  {methodName(r, lang)}
                </label>
                {r.code === 'cash' ? (
                  <p className="text-xs text-slate">{ts.cashAlways}</p>
                ) : (
                  r.enabled && (
                    <TextField
                      label={ts.merchant.replace('{method}', methodName(r, lang))}
                      dir="ltr"
                      autoComplete="off"
                      maxLength={40}
                      value={r.code_text}
                      onChange={(e) => change(r.code, { code_text: e.target.value })}
                    />
                  )
                )}
              </div>
            ))}
          </fieldset>
        </>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {saved && <Alert kind="success">{ts.saved}</Alert>}
      <Button type="submit" loading={busy} disabled={!rows || !valid} className="self-start">
        <Save size={18} aria-hidden="true" />
        {ts.save}
      </Button>
    </Form>
  )
}
