// Pure rules of the face-recognition loading (no browser access: tested with node --test).

/** After this long on the loading screen, the spinner gives way to a message and a retry button. */
export const LOAD_SLOW_MS = 30_000
/** A retry keeps a download that is still running; older than this it is considered stuck. */
export const LOAD_STALE_MS = 90_000

export type LoadStage = 'library' | 'models' | 'warmup' | 'ready'

/** Weight files of the four models (bytes), to move the bar while they download. */
export const MODEL_BYTES: Record<string, number> = {
  'faceres.bin': 6_978_814,
  'iris.bin': 2_599_092,
  'facemesh.bin': 1_477_958,
  'blazeface.bin': 538_928,
}

/** 0..1. `files` = weight files already received (none are requested when they are saved in the browser). */
export function loadProgress(stage: LoadStage, files: ReadonlySet<string>): number {
  if (stage === 'library') return 0.05
  if (stage === 'warmup') return 0.85
  if (stage === 'ready') return 1
  const total = Object.values(MODEL_BYTES).reduce((sum, n) => sum + n, 0)
  let done = 0
  for (const file of files) done += MODEL_BYTES[file] ?? 0
  return 0.2 + 0.6 * Math.min(1, done / total)
}

export type Connection = { saveData?: boolean; effectiveType?: string }

/** Background download only when it costs the person nothing they asked to save. */
export function mayPreload(online: boolean, connection: Connection | undefined): boolean {
  if (!online) return false
  if (connection?.saveData) return false
  return connection?.effectiveType !== '2g' && connection?.effectiveType !== 'slow-2g'
}
