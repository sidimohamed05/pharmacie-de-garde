import { Undo2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { DateText, Num, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { getLastImport, undoLastImport, type LastImport } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'

/** Owner / co-owner: undo the last upload, within 24 hours (050). */
export function UndoImport({ pharmacyId, onUndone }: { pharmacyId: string; onUndone: () => void }) {
  const { t } = useI18n()
  const tu = t.importUndo
  const [last, setLast] = useState<LastImport | null>(null)
  const [asking, setAsking] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [result, setResult] = useState<{ removed: number; restored: number; kept: number } | null>(null)

  const load = useCallback(async () => {
    try {
      setLast(await getLastImport(pharmacyId))
    } catch {
      setLast(null) // the card is only an extra: the importer works without it
    }
  }, [pharmacyId])
  useEffect(() => {
    void load()
  }, [load])

  const undo = async () => {
    if (!last) return
    setBusy(true)
    setError(null)
    try {
      setResult(await undoLastImport(pharmacyId, last.sync_id))
      onUndone()
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
      setAsking(false)
      void load()
    }
  }

  if (!last) return null
  return (
    <section className="flex flex-col gap-2 rounded-card border border-edge p-3">
      <h2 className="text-lg font-bold">{tu.title}</h2>
      <p className="text-sm text-slate">
        <DateText day={last.started_at.slice(0, 10)} /> <TimeOfDay iso={last.started_at} />
      </p>
      <p className="text-sm">
        <Template
          text={tu.info}
          values={{
            file: <bdi>{last.file_name ?? '—'}</bdi>,
            created: <Num value={last.created} />,
            changed: <Num value={last.changed} />,
            zeroed: <Num value={last.zeroed} />,
          }}
        />
      </p>
      {result && (
        <Alert kind="success">
          <Template text={tu.done} values={{ removed: <Num value={result.removed} />, restored: <Num value={result.restored} />, kept: <Num value={result.kept} /> }} />
        </Alert>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {last.undone_at ? (
        !result && <p className="text-sm text-slate">{tu.undone}</p>
      ) : !last.can_undo ? (
        <p className="text-sm text-slate">{tu.expired}</p>
      ) : asking ? (
        <div className="flex flex-col gap-2 rounded-control bg-warn-soft p-3">
          <p className="text-sm font-medium">{tu.confirm}</p>
          <div className="flex flex-wrap gap-2">
            <Button type="button" loading={busy} onClick={() => void undo()}>
              {tu.button}
            </Button>
            <Button type="button" variant="secondary" disabled={busy} onClick={() => setAsking(false)}>
              {t.bgte.back}
            </Button>
          </div>
        </div>
      ) : (
        <Button type="button" variant="secondary" className="self-start" onClick={() => setAsking(true)}>
          <Undo2 size={18} aria-hidden="true" />
          {tu.button}
        </Button>
      )}
    </section>
  )
}
