import { toJpeg } from '../lib/jpeg'
import { client, fail } from './client'

/*
 * Photos of the paper invoice (061): private bucket, <pharmacy>/<invoice>/<file>.jpg. The storage rules decide who may
 * read, add or remove; a short-lived link shows a photo.
 */

const BUCKET = 'purchase-invoices'
/** Large enough to read an A4 invoice; ~0.5–1.5 MB. */
const SIDE = 2200
const QUALITY = 0.82
const MAX_BYTES = 4 * 1024 * 1024
export const INVOICE_FILES_MAX = 10

export type InvoiceFile = { path: string; url: string }

const folderOf = (pharmacyId: string, invoiceId: string) => `${pharmacyId}/${invoiceId}`

/** Oldest first. */
export async function getInvoiceFiles(pharmacyId: string, invoiceId: string): Promise<InvoiceFile[]> {
  const bucket = client().storage.from(BUCKET)
  const folder = folderOf(pharmacyId, invoiceId)
  const { data, error } = await bucket.list(folder, { sortBy: { column: 'created_at', order: 'asc' } })
  if (error) fail('getInvoiceFiles', error)
  if (!data.length) return []
  const signed = await bucket.createSignedUrls(data.map((f) => `${folder}/${f.name}`), 3600)
  if (signed.error) fail('getInvoiceFiles', signed.error)
  return signed.data.flatMap((f) => (f.path && f.signedUrl ? [{ path: f.path, url: f.signedUrl }] : []))
}

/** The photos of a payment's receipt live beside the invoice photos, under the payment's key (066). */
export async function addInvoiceFile(pharmacyId: string, invoiceId: string, file: File): Promise<void> {
  if (!file.type.startsWith('image/')) throw new Error('image_unreadable')
  let blob: Blob
  try {
    blob = await toJpeg(file, SIDE, QUALITY)
  } catch {
    throw new Error('image_unreadable')
  }
  if (blob.size > MAX_BYTES) throw new Error('image_unreadable')
  const { error } = await client()
    .storage.from(BUCKET)
    .upload(`${folderOf(pharmacyId, invoiceId)}/${crypto.randomUUID()}.jpg`, blob, { contentType: 'image/jpeg', upsert: false })
  if (error) fail('addInvoiceFile', error)
}

export async function removeInvoiceFiles(paths: string[]): Promise<void> {
  if (!paths.length) return
  const { error } = await client().storage.from(BUCKET).remove(paths)
  if (error) fail('removeInvoiceFiles', error)
}
