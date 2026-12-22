import { FileUp, SearchCheck, ShieldCheck } from 'lucide-react'
import { useRef, useState, type ChangeEvent, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { Ltr, Num } from '../components/Numbers'
import { Template } from '../components/Template'
import { DataError, previewRegistryRelease, uploadRegistryRelease, type RegistryFileLine } from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from '../pro/errors'
import { monthFromFileName, readRegistryFile, RegistryFileError } from './registryFile'

type Chosen = { name: string; lines: RegistryFileLine[] }

/** A new edition: the CSV is read here, checked, then sent and compared with the catalog. */
export function UploadCard({ onUploaded }: { onUploaded: (releaseId: string) => void }) {
  const { t, lang } = useI18n()
  const tr = t.admin.registry
  const inputRef = useRef<HTMLInputElement>(null)
  const [reading, setReading] = useState(false)
  const [file, setFile] = useState<Chosen | null>(null)
  const [month, setMonth] = useState('')
  const [fileError, setFileError] = useState<RegistryFileError | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [sent, setSent] = useState<number | null>(null)

  const onFile = async (event: ChangeEvent<HTMLInputElement>) => {
    const chosen = event.target.files?.[0]
    if (!chosen) return
    setFileError(null)
    setError(null)
    setFile(null)
    setReading(true)
    try {
      setFile({ name: chosen.name, lines: await readRegistryFile(chosen) })
      setMonth(monthFromFileName(chosen.name))
    } catch (e) {
      if (!(e instanceof RegistryFileError)) console.error('[registry]', e)
      setFileError(e instanceof RegistryFileError ? e : new RegistryFileError('unreadable'))
    } finally {
      setReading(false)
      if (inputRef.current) inputRef.current.value = ''
    }
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!file || !/^\d{4}-\d{2}$/.test(month)) return
    setError(null)
    setSent(0)
    let id: string | null = null
    try {
      const releasedOn = `${month}-01`
      // A plain name for the journal; people read the month, written in their language.
      const name = `Répertoire national ${month}`
      id = await uploadRegistryRelease({ name, releasedOn, fileName: file.name, lines: file.lines }, setSent)
      await previewRegistryRelease(id)
    } catch (e) {
      const message = proErrorMessage(e, t)
      setError(e instanceof DataError && e.details ? `${message} (${e.details})` : message)
      setSent(null)
      if (!id) return
    }
    setSent(null)
    setFile(null)
    if (id) onUploaded(id)
  }

  const total = file?.lines.length ?? 0
  const flagged = file?.lines.filter((l) => l.a_verifier).length ?? 0

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <h2 className="text-lg">{tr.uploadTitle}</h2>
      <p className="text-slate">{tr.uploadIntro}</p>
      <p className="flex items-start gap-2 text-sm text-slate">
        <ShieldCheck size={18} aria-hidden="true" className="mt-0.5 shrink-0 text-teal-dark" />
        {tr.uploadSafe}
      </p>
      <input ref={inputRef} type="file" accept=".csv,text/csv" className="sr-only" tabIndex={-1} aria-hidden="true" onChange={(e) => void onFile(e)} />
      <Button
        type="button"
        variant={file ? 'secondary' : 'primary'}
        loading={reading}
        loadingLabel={tr.reading}
        disabled={sent !== null}
        className="self-start"
        onClick={() => inputRef.current?.click()}
      >
        <FileUp size={18} aria-hidden="true" />
        {file ? tr.otherFile : tr.chooseFile}
      </Button>
      {fileError && (
        <Alert kind="error">
          <Template text={tr.fileErrors[fileError.code]} values={{ detail: <Ltr>{fileError.detail}</Ltr> }} />
        </Alert>
      )}

      {file && (
        <Form onSubmit={(e) => void submit(e)} className="flex flex-col gap-4 border-t border-edge pt-4">
          <p>
            <Ltr className="font-semibold break-all">{file.name}</Ltr>
            <span className="block text-sm text-slate">
              <Template text={flagged > 0 ? tr.fileSummaryFlagged : tr.fileSummary} values={{ lines: <Num value={total} />, flagged: <Num value={flagged} /> }} />
            </span>
          </p>
          <div className="max-w-60">
            <TextField label={tr.month} type="month" lang={lang} dir="ltr" required min="2000-01" value={month} onChange={(e) => setMonth(e.target.value)} hint={tr.monthHint} />
          </div>
          {sent !== null ? (
            <div aria-live="polite" className="flex flex-col gap-2">
              <p className="font-semibold">
                {sent < total ? <Template text={tr.sending} values={{ done: <Num value={sent} />, total: <Num value={total} /> }} /> : tr.comparing}
              </p>
              <div className="h-3 overflow-hidden rounded-full bg-mist">
                <div className="h-full rounded-full bg-teal transition-[width]" style={{ width: `${(sent / total) * 100}%` }} />
              </div>
            </div>
          ) : (
            <Button type="submit" className="self-start">
              <SearchCheck size={18} aria-hidden="true" />
              {tr.uploadButton}
            </Button>
          )}
        </Form>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </section>
  )
}
