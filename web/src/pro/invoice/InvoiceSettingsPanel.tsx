import { ImagePlus, Plus, Save, Trash2 } from 'lucide-react'
import { useEffect, useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { getInvoiceSettings, setInvoiceSettings } from '../../data'
import { useI18n } from '../../i18n/context'
import { toLogo } from '../../lib/logo'
import { proErrorMessage } from '../errors'
import { PaperWidthChips } from './PaperWidthChips'
import { usePaperWidth } from './paperWidth'

const MAX_PHONES = 4

type Draft = { name: string; nif: string; phones: string[]; bank_name: string; bank_account: string; logo: string | null }

/** Owner / co-owner: the header of the invoices (071), one per pharmacy, the same on all its devices. */
export function InvoiceSettingsPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const ti = t.invoice
  const [draft, setDraft] = useState<Draft | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)
  // Of this device, applied at once: not part of what « save » sends.
  const [width, setWidth] = usePaperWidth()

  useEffect(() => {
    let active = true
    getInvoiceSettings(pharmacyId).then(
      (s) =>
        active &&
        setDraft({
          name: s.name,
          nif: s.nif ?? '',
          phones: s.phones.length ? s.phones : [''],
          bank_name: s.bank_name ?? '',
          bank_account: s.bank_account ?? '',
          logo: s.logo,
        }),
      (e: unknown) => active && setError(proErrorMessage(e, t)),
    )
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const change = (patch: Partial<Draft>) => {
    setSaved(false)
    setDraft((d) => d && { ...d, ...patch })
  }

  const pick = async (file: File | undefined) => {
    if (!file) return
    setError(null)
    try {
      change({ logo: await toLogo(file) })
    } catch {
      setError(ti.badImage)
    }
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!draft) return
    setBusy(true)
    setError(null)
    setSaved(false)
    try {
      await setInvoiceSettings(pharmacyId, {
        ...draft,
        // Arabic-Indic digits are accepted on the keyboard.
        phones: draft.phones.map((p) => p.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).trim()).filter(Boolean),
      })
      setSaved(true)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <div>
        <h2 className="font-semibold">{ti.settingsTitle}</h2>
        <p className="text-sm text-slate">{ti.settingsLead}</p>
      </div>
      {draft && (
        <>
          <TextField label={ti.name} required maxLength={120} dir="auto" value={draft.name} onChange={(e) => change({ name: e.target.value })} />
          <TextField label="NIF" maxLength={40} dir="ltr" autoComplete="off" value={draft.nif} onChange={(e) => change({ nif: e.target.value })} />
          <fieldset className="flex flex-col gap-2">
            <legend className="mb-1 text-sm font-medium">{ti.phones}</legend>
            {draft.phones.map((phone, i) => (
              <input
                key={i}
                type="tel"
                dir="ltr"
                aria-label={ti.phones}
                maxLength={30}
                className="h-11 w-full rounded-control border border-edge bg-white px-3 text-navy"
                value={phone}
                onChange={(e) => change({ phones: draft.phones.map((p, j) => (j === i ? e.target.value.replace(/[^\d٠-٩+ ().-]/g, '') : p)) })}
              />
            ))}
            {draft.phones.length < MAX_PHONES && (
              <Button type="button" variant="secondary" className="self-start" onClick={() => change({ phones: [...draft.phones, ''] })}>
                <Plus size={18} aria-hidden="true" />
                {ti.addPhone}
              </Button>
            )}
          </fieldset>
          <TextField label={ti.bank} maxLength={80} dir="auto" value={draft.bank_name} onChange={(e) => change({ bank_name: e.target.value })} />
          <TextField label={ti.account} maxLength={60} dir="ltr" autoComplete="off" value={draft.bank_account} onChange={(e) => change({ bank_account: e.target.value })} />
          <div className="flex flex-col gap-2">
            <p className="text-sm font-medium">{ti.logo}</p>
            {draft.logo && <img src={draft.logo} alt={ti.logo} className="max-h-20 max-w-40 self-start rounded-control border border-edge object-contain p-1" />}
            <div className="flex flex-wrap gap-2">
              <label className="inline-flex h-11 cursor-pointer items-center gap-2 rounded-control border border-edge px-4 font-semibold hover:bg-mist">
                <ImagePlus size={18} aria-hidden="true" />
                {ti.pickLogo}
                <input
                  type="file"
                  accept="image/*"
                  className="sr-only"
                  onChange={(e) => {
                    void pick(e.target.files?.[0])
                    e.target.value = ''
                  }}
                />
              </label>
              {draft.logo && (
                <Button type="button" variant="secondary" onClick={() => change({ logo: null })}>
                  <Trash2 size={18} aria-hidden="true" />
                  {ti.removeLogo}
                </Button>
              )}
            </div>
          </div>
        </>
      )}
      <PaperWidthChips value={width} onChange={setWidth} />
      {error && <Alert kind="error">{error}</Alert>}
      {saved && <Alert kind="success">{ti.saved}</Alert>}
      <Button type="submit" loading={busy} disabled={!draft} className="self-start">
        <Save size={18} aria-hidden="true" />
        {ti.save}
      </Button>
    </Form>
  )
}
