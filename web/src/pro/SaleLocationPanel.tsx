import { MapPin, MapPinOff, Monitor, Save, Trash2 } from 'lucide-react'
import { useCallback, useEffect, useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { DateText, Distance, Num, Price, TimeOfDay } from '../components/Numbers'
import { Template } from '../components/Template'
import {
  approveSaleDevice,
  getSaleDevices,
  getSaleLocationEvents,
  getSaleLocationRule,
  revokeSaleDevice,
  setSaleLocationSettings,
  type SaleDevice,
  type SaleLocationEvent,
  type SaleLocationRule,
} from '../data'
import { useI18n } from '../i18n/context'
import { saleDeviceToken } from '../lib/saleDevice'
import { proErrorMessage } from './errors'

/** Owner / co-owner: sales inside the pharmacy only, the approved computers, and what was flagged (059). */
export function SaleLocationPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const ts = t.saleLocation
  const [rule, setRule] = useState<SaleLocationRule | null>(null)
  const [enabled, setEnabled] = useState(false)
  const [radius, setRadius] = useState('100')
  const [devices, setDevices] = useState<SaleDevice[]>([])
  const [events, setEvents] = useState<SaleLocationEvent[]>([])
  const [name, setName] = useState<string>(ts.deviceDefault)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)

  const loadDevices = useCallback(async () => {
    setDevices(await getSaleDevices(pharmacyId, saleDeviceToken()))
  }, [pharmacyId])

  useEffect(() => {
    let active = true
    Promise.all([getSaleLocationRule(pharmacyId, saleDeviceToken()), getSaleDevices(pharmacyId, saleDeviceToken()), getSaleLocationEvents(pharmacyId)]).then(
      ([r, d, e]) => {
        if (!active) return
        setRule(r)
        setEnabled(r.enabled)
        setRadius(String(r.radius_m))
        setDevices(d)
        setEvents(e)
      },
      (e: unknown) => active && setError(proErrorMessage(e, t)),
    )
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const metres = Number(radius)
  const valid = Number.isInteger(metres) && metres >= 50 && metres <= 300

  const run = async (action: () => Promise<void>) => {
    setBusy(true)
    setError(null)
    setSaved(false)
    try {
      await action()
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  const save = (event: FormEvent) => {
    event.preventDefault()
    if (!valid) return
    void run(async () => {
      await setSaleLocationSettings(pharmacyId, enabled, metres)
      setSaved(true)
    })
  }

  const approve = (event: FormEvent) => {
    event.preventDefault()
    const token = saleDeviceToken()
    if (!name.trim()) return
    void run(async () => {
      if (!token) throw new Error('invalid_device')
      await approveSaleDevice(pharmacyId, token, name.trim())
      await loadDevices()
    })
  }

  const current = devices.find((d) => d.is_current)

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <h2 className="font-semibold">{ts.title}</h2>
      {rule && (
        <>
          <Form onSubmit={save} className="flex flex-col gap-3">
            <label className="flex min-h-11 items-center gap-3 text-sm font-medium">
              <input
                type="checkbox"
                className="size-5 accent-navy"
                checked={enabled}
                onChange={(e) => {
                  setEnabled(e.target.checked)
                  setSaved(false)
                }}
              />
              {ts.only}
            </label>
            <p className="text-sm text-slate">{ts.explain}</p>
            {(rule.lat === null || rule.lng === null) && <Alert kind="error">{t.pro.errors.pharmacy_location_missing}</Alert>}
            {enabled && (
              <TextField
                label={ts.radius}
                inputMode="numeric"
                dir="ltr"
                value={radius}
                onChange={(e) => {
                  setRadius(e.target.value.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/\D/g, '').slice(0, 3))
                  setSaved(false)
                }}
                hint={ts.radiusHint}
              />
            )}
            {saved && <Alert kind="success">{ts.saved}</Alert>}
            <Button type="submit" loading={busy} disabled={enabled && !valid} className="self-start">
              <Save size={18} aria-hidden="true" />
              {ts.save}
            </Button>
          </Form>

          <div className="flex flex-col gap-3 border-t border-edge pt-4">
            <h3 className="font-semibold">{ts.devices}</h3>
            <p className="text-sm text-slate">{ts.devicesExplain}</p>
            {devices.length > 0 && (
              <ul className="flex flex-col gap-2">
                {devices.map((d) => (
                  <li key={d.id} className="flex items-center gap-3 rounded-control border border-edge p-3">
                    <Monitor size={20} aria-hidden="true" className="shrink-0 text-navy" />
                    <div className="min-w-0 flex-1">
                      <p className="font-semibold break-words">
                        <bdi>{d.name}</bdi>
                        {d.is_current && <span className="ms-2 rounded-full bg-teal-soft px-2 py-0.5 text-xs">{ts.thisDevice}</span>}
                      </p>
                      <p className="text-xs text-slate">
                        <DateText day={d.added_at.slice(0, 10)} />
                        {d.added_by && (
                          <>
                            {' · '}
                            <bdi>{d.added_by}</bdi>
                          </>
                        )}
                      </p>
                    </div>
                    <Button
                      type="button"
                      variant="secondary"
                      disabled={busy}
                      onClick={() =>
                        window.confirm(ts.revokeConfirm.replace('{name}', d.name)) &&
                        void run(async () => {
                          await revokeSaleDevice(pharmacyId, d.id)
                          await loadDevices()
                        })
                      }
                    >
                      <Trash2 size={16} aria-hidden="true" />
                      {ts.revoke}
                    </Button>
                  </li>
                ))}
              </ul>
            )}
            {!current && (
              <Form onSubmit={approve} className="flex flex-col gap-3">
                <TextField label={ts.deviceName} required maxLength={40} value={name} onChange={(e) => setName(e.target.value)} />
                <Button type="submit" variant="secondary" loading={busy} className="self-start">
                  <Monitor size={18} aria-hidden="true" />
                  {ts.approve}
                </Button>
              </Form>
            )}
          </div>

          <div className="flex flex-col gap-3 border-t border-edge pt-4">
            <h3 className="font-semibold">{ts.journal}</h3>
            {events.length === 0 ? (
              <p className="text-sm text-slate">{ts.journalEmpty}</p>
            ) : (
              <ul className="flex max-h-96 flex-col divide-y divide-edge overflow-y-auto">
                {events.map((e) => (
                  <li key={e.id} className="flex flex-col gap-1 py-2 text-sm">
                    <p className="flex items-start gap-2 font-semibold">
                      <MapPinOff size={16} aria-hidden="true" className="mt-1 shrink-0 text-warn-ink" />
                      <span>
                        {ts.status[e.status]}
                        {e.distance_m !== null && (e.status === 'outside' || e.status === 'mock') && (
                          <>
                            {' · '}
                            <Distance meters={e.distance_m} />
                          </>
                        )}
                      </span>
                    </p>
                    <p className="text-slate">
                      <DateText day={e.sold_at.slice(0, 10)} /> · <TimeOfDay iso={e.sold_at} />
                      {' · '}
                      <bdi>{e.person ?? t.transactions.deletedAccount}</bdi>
                      {e.total !== null && (
                        <>
                          {' · '}
                          <Price value={e.total} />
                        </>
                      )}
                      {e.offline && ` · ${ts.offlineSale}`}
                    </p>
                    <p className="flex flex-wrap gap-x-3 text-slate">
                      {e.accuracy_m !== null && (
                        <span>
                          <Template text={ts.accuracy} values={{ m: <Num value={e.accuracy_m} /> }} />
                        </span>
                      )}
                      {e.lat !== null && e.lng !== null && (
                        <a
                          className="inline-flex min-h-11 items-center gap-1 font-semibold text-teal-dark underline"
                          href={`https://www.google.com/maps?q=${e.lat},${e.lng}`}
                          target="_blank"
                          rel="noreferrer"
                        >
                          <MapPin size={14} aria-hidden="true" />
                          {ts.seeOnMap}
                        </a>
                      )}
                    </p>
                  </li>
                ))}
              </ul>
            )}
          </div>
        </>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </section>
  )
}
