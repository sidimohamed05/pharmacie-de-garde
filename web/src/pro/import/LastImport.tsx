import { TriangleAlert, Undo2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { DateText, Num, TimeOfDay } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { getLastStockImport, undoStockImport, type LastImport as Last } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'

/** The pharmacy's last import, with its undo button. Remount (key) to read it again. */
export function LastImport({ pharmacyId, onUndone }: { pharmacyId: string; onUndone?: () => void }) {
  const { t } = useI18n()
  const ti = t.pro.import
  const tl = ti.last
  const [last, setLast] = useState<Last | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [undone, setUndone] = useState<{ changed: number } | null>(null)

  const load = useCallback(() => getLastStockImport(pharmacyId).catch(() => null), [pharmacyId]) // logged by the data layer
  useEffect(() => {
    let active = true
    void load().then((l) => {
      if (active) setLast(l)
    })
    return () => {
      active = false
    }
  }, [load])

  const undo = async () => {
    if (!last || !window.confirm(tl.confirm)) return
    setBusy(true)
    setError(null)
    try {
      const result = await undoStockImport(last.id)
      setUndone({ changed: result.changed_since })
      onUndone?.()
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setLast(await load())
    setBusy(false)
  }

  if (undone) {
    return (
      <Alert kind="success">
        {tl.undone}
        {undone.changed > 0 && (
          <p>
            <Template text={tl.changed} values={{ medicines: <Plural n={undone.changed} forms={ti.medicines} /> }} />
          </p>
        )}
      </Alert>
    )
  }
  if (!last || (!last.can_undo && !error)) return null
  return (
    <section className="flex flex-col gap-2 rounded-card border border-edge bg-white p-4">
      <h2 className="text-sm font-semibold text-slate">{tl.title}</h2>
      <p>
        {last.file_name && (
          <>
            <bdi className="font-medium break-all">{last.file_name}</bdi>
            {' · '}
          </>
        )}
        <DateText day={last.created_at.slice(0, 10)} /> <TimeOfDay iso={last.created_at} />
      </p>
      <p className="text-sm text-slate">
        <Template text={tl.summary} values={{ added: <Num value={last.added} />, updated: <Num value={last.updated} /> }} />
      </p>
      {!last.complete && (
        <p className="inline-flex items-center gap-1.5 text-sm text-warn-ink">
          <TriangleAlert size={16} aria-hidden="true" className="shrink-0" />
          {tl.partial}
        </p>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {last.can_undo && (
        <Button type="button" variant="secondary" className="self-start" loading={busy} loadingLabel={tl.undoing} onClick={() => void undo()}>
          <Undo2 size={18} aria-hidden="true" />
          {tl.undo}
        </Button>
      )}
    </section>
  )
}
