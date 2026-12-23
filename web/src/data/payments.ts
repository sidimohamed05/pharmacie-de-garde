import { client, fail, failServer } from './client'

/*
 * Manual payment of the subscription (031). The owner pays by phone (Bankily, Masrvi, Sedad), then
 * declares the transaction here; a supervisor confirms or refuses. The amount is computed by the server.
 * Receipt (optional): private Storage bucket, <pharmacy_id>/<request_id>.jpg, read with a short signed link.
 */

export const PAYMENT_METHODS = ['bankily', 'masrvi', 'sedad'] as const
export type PaymentMethod = (typeof PAYMENT_METHODS)[number]
export type PaymentStatus = 'pending' | 'confirmed' | 'rejected'

export type PaymentOptions = {
  /** Annual price of this pharmacy (12 months): shown to its owner only. */
  price_mru: number
  months: number[]
  max_pending: number
  /** Only the methods a supervisor gave a receiving number to. */
  methods: { method: PaymentMethod; number: string }[]
}

export async function getPaymentOptions(pharmacyId: string): Promise<PaymentOptions> {
  const { data, error } = await client().rpc('payment_options', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getPaymentOptions', error)
  return data as PaymentOptions
}

export type NewPaymentRequest = { id: string; amount_mru: number; months: number; receipt_folder: string }

/** Owner. Stable refusals: invalid_months, invalid_method, invalid_reference, reference_used, too_many_pending, demo_pharmacy. */
export async function createPaymentRequest(pharmacyId: string, method: PaymentMethod, reference: string, months: number): Promise<NewPaymentRequest> {
  const { data, error } = await client().rpc('create_payment_request', {
    p_pharmacy_id: pharmacyId,
    p_method: method,
    p_reference: reference,
    p_months: months,
  })
  if (error) failServer('createPaymentRequest', error)
  return data as NewPaymentRequest
}

/** Largest side and quality of the receipt sent: a phone photo becomes ~200–500 KB, well under the 2 MB of the bucket. */
const RECEIPT_SIDE = 1600
const RECEIPT_QUALITY = 0.82
export const RECEIPT_MAX_BYTES = 2 * 1024 * 1024

/** Re-encodes the image as JPEG (also drops its metadata, e.g. the GPS position of the photo). */
async function toJpeg(file: Blob): Promise<Blob> {
  const bitmap = await createImageBitmap(file)
  const scale = Math.min(1, RECEIPT_SIDE / Math.max(bitmap.width, bitmap.height))
  const canvas = document.createElement('canvas')
  canvas.width = Math.round(bitmap.width * scale)
  canvas.height = Math.round(bitmap.height * scale)
  canvas.getContext('2d')?.drawImage(bitmap, 0, 0, canvas.width, canvas.height)
  bitmap.close()
  return new Promise((resolve, reject) =>
    canvas.toBlob((blob) => (blob ? resolve(blob) : reject(new Error('receipt_unreadable'))), 'image/jpeg', RECEIPT_QUALITY),
  )
}

/** Owner, right after createPaymentRequest; once per request, while it waits. */
export async function uploadPaymentReceipt(receiptFolder: string, file: File): Promise<void> {
  if (!file.type.startsWith('image/')) throw new Error('receipt_not_image')
  let blob: Blob
  try {
    blob = await toJpeg(file)
  } catch {
    throw new Error('receipt_unreadable')
  }
  if (blob.size > RECEIPT_MAX_BYTES) throw new Error('receipt_too_big')
  const { error } = await client().storage.from('payment-receipts').upload(`${receiptFolder}.jpg`, blob, { contentType: 'image/jpeg', upsert: false })
  if (error) fail('uploadPaymentReceipt', error)
}

/** Short-lived link to a receipt (owner of the pharmacy, or supervisor). */
export async function getReceiptUrl(path: string): Promise<string> {
  const { data, error } = await client().storage.from('payment-receipts').createSignedUrl(path, 120)
  if (error || !data) fail('getReceiptUrl', error)
  return data.signedUrl
}

export type PaymentRequest = {
  id: string
  method: PaymentMethod
  reference: string
  months: number
  amount_mru: number
  status: PaymentStatus
  reject_reason: string | null
  created_at: string
  decided_at: string | null
  /** End of the subscription after the confirm. */
  ends_at_after: string | null
  receipt_path: string | null
}

/** Owner: every request of the pharmacy, newest first. */
export async function getMyPaymentRequests(pharmacyId: string): Promise<PaymentRequest[]> {
  const { data, error } = await client().rpc('my_payment_requests', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getMyPaymentRequests', error)
  return (data as PaymentRequest[] | null) ?? []
}

// ---------------------------------------------------------------------------- supervisor

export type AdminPaymentRequest = PaymentRequest & {
  pharmacy_id: string
  pharmacy_name: string
  quartier: string | null
  owner_name: string | null
  owner_phone: string | null
  /** Number the money was to be sent to when it was declared. */
  receiver: string | null
  decided_by_name: string | null
  /** Current end of the subscription. */
  ends_at: string | null
}

export type AdminPayments = { pending: number; items: AdminPaymentRequest[] }

export const ADMIN_PAYMENTS_PAGE = 100

/** Waiting first (oldest first), then the decided ones (newest first). */
export async function getAdminPayments(offset = 0): Promise<AdminPayments> {
  const { data, error } = await client().rpc('admin_payment_requests', { p_limit: ADMIN_PAYMENTS_PAGE, p_offset: offset })
  if (error) failServer('getAdminPayments', error)
  return data as AdminPayments
}

/** Adds the months: after the current end if running, from today if ended. Returns the new end. */
export async function confirmPayment(requestId: string): Promise<string> {
  const { data, error } = await client().rpc('admin_confirm_payment', { p_request_id: requestId })
  if (error) failServer('confirmPayment', error)
  return (data as { ends_at: string }).ends_at
}

export async function rejectPayment(requestId: string, reason: string): Promise<void> {
  const { error } = await client().rpc('admin_reject_payment', { p_request_id: requestId, p_reason: reason })
  if (error) failServer('rejectPayment', error)
}

/** price_mru = default annual price (12 months). */
export type PaymentSettings = { price_mru: number; bankily_number: string | null; masrvi_number: string | null; sedad_number: string | null }

export async function getPaymentSettings(): Promise<PaymentSettings> {
  const { data, error } = await client().rpc('admin_payment_settings')
  if (error) failServer('getPaymentSettings', error)
  return data as PaymentSettings
}

/** An empty number hides the method from the pharmacists. */
export async function setPaymentSettings(s: PaymentSettings): Promise<void> {
  const { error } = await client().rpc('admin_set_payment_settings', {
    p_price_mru: s.price_mru,
    p_bankily: s.bankily_number ?? '',
    p_masrvi: s.masrvi_number ?? '',
    p_sedad: s.sedad_number ?? '',
  })
  if (error) failServer('setPaymentSettings', error)
}
