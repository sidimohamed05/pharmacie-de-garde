import { client, failServer } from './client'

/*
 * National medicine registry (020), supervisors only: the server checks every call.
 * An edition is uploaded by batches, compared with the catalog, then applied.
 */

/** One line of the CSV, with its column names (see scripts/parse_registry.py). Numbers as text, '' = none. */
export type RegistryFileLine = {
  n: string
  nom: string
  dci: string
  forme: string
  prix_devise: string
  devise: string
  titulaire: string
  source: string
  pght: string
  camec: string
  prix_grossiste: string
  prix_public_mru: string
  a_verifier: string
}

export const REGISTRY_LINE_KINDS = ['review', 'price_changed', 'new', 'merged', 'returned', 'unchanged', 'duplicate', 'skipped'] as const
export const REGISTRY_MEDICINE_KINDS = ['left', 'unmatched'] as const
export type RegistryLineKind = (typeof REGISTRY_LINE_KINDS)[number]
export type RegistryMedicineKind = (typeof REGISTRY_MEDICINE_KINDS)[number]
export type RegistryKind = RegistryLineKind | RegistryMedicineKind

export type RegistryCounts = Record<RegistryKind, number> & {
  total: number
  uploaded: number
  applied: number
  previewed_at: string | null
  applied_at: string | null
  left_with_suggestion: number
  unmatched_with_suggestion: number
}

export type RegistryRelease = RegistryCounts & {
  id: string
  name: string
  /** Month of the edition ("2026-03-01"). */
  released_on: string
  file_name: string | null
  created_at: string
}

/** A line of the edition, as found by the preview. */
export type RegistryLine = {
  n: number
  name: string
  dci: string | null
  form: string | null
  holder: string | null
  source: string | null
  price: number | null
  previous_price: number | null
  to_check: string | null
  reason: 'duplicate' | 'to_check' | 'no_price' | 'price_jump' | 'name_taken' | null
  decision: 'accept' | 'skip' | null
  applied: boolean
  /** The catalog medicine it was recognised as. */
  medicine: { id: string; name: string; form: string | null } | null
}

/** A catalog medicine that no line of the edition matches. */
export type RegistryMedicine = {
  medicine_id: string
  name: string
  dci: string | null
  form: string | null
  holder: string | null
  price: number | null
  verified: boolean
  decision: 'link' | 'separate' | null
  line_n: number | null
  /** How many pharmacies have it in their stock list. */
  pharmacies: number
  suggestions: { n: number; name: string; dci: string | null; form: string | null; holder: string | null; price: number | null }[]
}

export const REGISTRY_PAGE_SIZE = 50
const UPLOAD_SIZE = 400 // the server takes 500 lines at most

/** May this account open the supervisor pages? */
export async function isAdmin(): Promise<boolean> {
  const { data, error } = await client().rpc('is_admin')
  if (error) failServer('isAdmin', error)
  return data === true
}

/** Every edition, newest first. */
export async function getRegistryReleases(): Promise<RegistryRelease[]> {
  const { data, error } = await client().rpc('list_registry_releases')
  if (error) failServer('getRegistryReleases', error)
  return (data as RegistryRelease[] | null) ?? []
}

/** Sends a new edition (nothing changes in the catalog yet). Returns its id. */
export async function uploadRegistryRelease(
  release: { name: string; releasedOn: string; fileName: string; lines: RegistryFileLine[] },
  onProgress: (done: number) => void,
): Promise<string> {
  const { data, error } = await client().rpc('start_registry_release', {
    p_name: release.name,
    p_released_on: release.releasedOn,
    p_file_name: release.fileName,
    p_total_lines: release.lines.length,
  })
  if (error) failServer('uploadRegistryRelease', error)
  const id = data as string
  try {
    for (let i = 0; i < release.lines.length; i += UPLOAD_SIZE) {
      const part = release.lines.slice(i, i + UPLOAD_SIZE)
      const { error } = await client().rpc('upload_registry_lines', { p_release_id: id, p_lines: part })
      if (error) failServer('uploadRegistryRelease', error)
      onProgress(i + part.length)
    }
  } catch (error) {
    // Half an edition is useless: remove it (it stays listed as incomplete if this fails too).
    await deleteRegistryDraft(id).catch(() => undefined)
    throw error
  }
  return id
}

/** Compares the edition with the catalog. Writes nothing in the catalog. */
export async function previewRegistryRelease(releaseId: string): Promise<RegistryCounts> {
  const { data, error } = await client().rpc('preview_registry_release', { p_release_id: releaseId })
  if (error) failServer('previewRegistryRelease', error)
  return data as RegistryCounts
}

type Page<T> = { total: number; items: T[] }

async function previewItems<T>(releaseId: string, kind: RegistryKind, search: string, page: number): Promise<Page<T>> {
  const { data, error } = await client().rpc('registry_preview_items', {
    p_release_id: releaseId,
    p_kind: kind,
    p_search: search || null,
    p_offset: page * REGISTRY_PAGE_SIZE,
    p_limit: REGISTRY_PAGE_SIZE,
  })
  if (error) failServer('previewItems', error)
  return data as Page<T>
}

/** `page` starts at 0. */
export function getRegistryLines(releaseId: string, kind: RegistryLineKind, search: string, page: number): Promise<Page<RegistryLine>> {
  return previewItems<RegistryLine>(releaseId, kind, search, page)
}

export function getRegistryMedicines(releaseId: string, kind: RegistryMedicineKind, search: string, page: number): Promise<Page<RegistryMedicine>> {
  return previewItems<RegistryMedicine>(releaseId, kind, search, page)
}

/** 'accept' the lines as they are, 'skip' them, or null = undecided again. */
export async function decideRegistryLines(releaseId: string, lines: number[], decision: 'accept' | 'skip' | null): Promise<RegistryCounts> {
  const { data, error } = await client().rpc('decide_registry_lines', { p_release_id: releaseId, p_lines: lines, p_decision: decision })
  if (error) failServer('decideRegistryLines', error)
  return data as RegistryCounts
}

/** A catalog medicine is this line of the edition, is 'separate' (not in the registry), or null = undecided again. */
export async function decideRegistryMedicine(releaseId: string, medicineId: string, decision: number | 'separate' | null): Promise<RegistryCounts> {
  const { data, error } = await client().rpc('decide_registry_medicine', {
    p_release_id: releaseId,
    p_medicine_id: medicineId,
    p_line_n: typeof decision === 'number' ? decision : null,
    p_undo: decision === null,
  })
  if (error) failServer('decideRegistryMedicine', error)
  return data as RegistryCounts
}

/** Writes the edition in the catalog, all or nothing. Undecided lines stay out; applying again adds them once decided. */
export async function applyRegistryRelease(releaseId: string): Promise<RegistryCounts> {
  const { data, error } = await client().rpc('apply_registry_release', { p_release_id: releaseId })
  if (error) failServer('applyRegistryRelease', error)
  return data as RegistryCounts
}

/** Only an edition that was never applied. */
export async function deleteRegistryDraft(releaseId: string): Promise<void> {
  const { error } = await client().rpc('delete_registry_draft', { p_release_id: releaseId })
  if (error) failServer('deleteRegistryDraft', error)
}
