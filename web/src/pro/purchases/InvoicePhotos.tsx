import { Camera, ImagePlus, LoaderCircle, Trash2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { addInvoiceFile, getInvoiceFiles, INVOICE_FILES_MAX, removeInvoiceFiles, type InvoiceFile } from '../../data'
import { useI18n } from '../../i18n/context'

const pick =
  'inline-flex min-h-11 cursor-pointer items-center gap-2 rounded-control border border-edge bg-white px-3 text-sm font-bold hover:bg-mist focus-within:outline-2 focus-within:outline-navy'

/** Photos of the paper invoice. `ensureSaved` writes a new invoice first: a photo belongs to a saved one. */
export function InvoicePhotos({
  pharmacyId,
  invoiceId,
  exists,
  canAdd,
  canRemove,
  ensureSaved,
  title,
}: {
  pharmacyId: string
  invoiceId: string
  /** false: not saved yet, so there is nothing to list. */
  exists: boolean
  canAdd: boolean
  canRemove: boolean
  ensureSaved?: () => Promise<boolean>
  /** Another name for these photos (the receipt of a payment). */
  title?: string
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const [files, setFiles] = useState<InvoiceFile[]>([])
  const [open, setOpen] = useState<InvoiceFile | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    try {
      setFiles(await getInvoiceFiles(pharmacyId, invoiceId))
    } catch {
      setError(tp.photoError)
    }
  }, [pharmacyId, invoiceId, tp])

  useEffect(() => {
    if (exists) void load()
  }, [exists, load])

  const add = async (picked: File[]) => {
    if (!picked.length) return
    setError(null)
    setBusy(true)
    try {
      if (ensureSaved && !(await ensureSaved())) return
      for (const file of picked.slice(0, INVOICE_FILES_MAX - files.length)) await addInvoiceFile(pharmacyId, invoiceId, file)
      await load()
    } catch {
      setError(tp.photoError)
      await load()
    } finally {
      setBusy(false)
    }
  }

  const remove = async (path: string) => {
    setBusy(true)
    setError(null)
    try {
      await removeInvoiceFiles([path])
      setOpen(null)
      await load()
    } catch {
      setOpen(null)
      setError(tp.photoError)
    }
    setBusy(false)
  }

  const input = (capture: boolean) => (
    <input
      type="file"
      accept="image/*"
      capture={capture ? 'environment' : undefined}
      multiple={!capture}
      disabled={busy}
      className="sr-only"
      onChange={(e) => {
        const picked = [...(e.target.files ?? [])]
        e.target.value = ''
        void add(picked)
      }}
    />
  )

  return (
    <section aria-label={title ?? tp.photos} className="flex flex-col gap-2 rounded-card border border-edge bg-white p-4">
      <h2 className="font-bold">
        {title ?? tp.photos}
        {files.length > 0 && (
          <>
            {' '}
            (<Num value={files.length} />)
          </>
        )}
      </h2>
      {files.length === 0 ? (
        <p className="text-sm text-slate">{tp.noPhotos}</p>
      ) : (
        <ul className="flex flex-wrap gap-2">
          {files.map((f, i) => (
            <li key={f.path}>
              <button type="button" onClick={() => setOpen(f)} aria-label={`${tp.photo} ${i + 1}`} className="block size-20 overflow-hidden rounded-control border border-edge">
                <img src={f.url} alt="" className="size-full object-cover" />
              </button>
            </li>
          ))}
        </ul>
      )}
      {canAdd && files.length < INVOICE_FILES_MAX && (
        <div className="flex flex-wrap gap-2">
          <label className={pick}>
            <Camera size={18} aria-hidden="true" />
            {tp.takePhoto}
            {input(true)}
          </label>
          <label className={pick}>
            <ImagePlus size={18} aria-hidden="true" />
            {tp.attachImage}
            {input(false)}
          </label>
        </div>
      )}
      {busy && (
        <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
          <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      )}
      {error && <Alert kind="error">{error}</Alert>}

      <BottomSheet open={open !== null} onClose={() => setOpen(null)} title={tp.photo}>
        {open && (
          <div className="flex flex-col gap-3">
            <img src={open.url} alt={tp.photo} className="w-full rounded-control" />
            <a href={open.url} target="_blank" rel="noreferrer" className="self-start font-bold text-teal-dark underline">
              {tp.openPhoto}
            </a>
            {canRemove && (
              <Button type="button" variant="danger" loading={busy} onClick={() => void remove(open.path)}>
                <Trash2 size={18} aria-hidden="true" />
                {tp.removePhoto}
              </Button>
            )}
          </div>
        )}
      </BottomSheet>
    </section>
  )
}
