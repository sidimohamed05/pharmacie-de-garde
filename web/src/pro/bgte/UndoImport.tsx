import { Undo2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { DateText, Num, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { DataError, getLastImport, undoLastImport, type LastImport } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'

/** When the undo (050) reached the app: an older upload kept nothing to go back to. */
const UNDO_SINCE = Date.parse('2026-12-26T12:44:11Z')

const canUndo = (last: LastImport) => last.can_undo && Date.parse(last.started_at) >= UNDO_SINCE && Date.parse(last.until) > Date.now()

/** Owner / co-owner: undo the last upload, within 24 hours (050). Nothing is shown when there is nothing to undo. */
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
      setError(failure(e))
    } finally {
      setBusy(false)
      setAsking(false)
      void load()
    }
  }

  /** The server undoes everything or nothing; only a lost answer leaves the question open. */
  function failure(e: unknown): string {
    const code = e instanceof DataError ? (e.cause as { code?: string } | null)?.code : undefined
    if (!code) return tu.lost
    if (code === '57014') return `${tu.timeout} ${tu.nothingChanged}`
    const known = e instanceof Error && e.message in t.pro.errors
    return `${known ? proErrorMessage(e, t) : tu.failed.replace('{code}', code)} ${tu.nothingChanged}`
  }

  if (!last || (!canUndo(last) && !result && !error)) return null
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
      {!canUndo(last) ? null : asking ? (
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
