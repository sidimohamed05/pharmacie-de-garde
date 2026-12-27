import type { Config, FaceResult, Human } from '@vladmandic/human'

/** Minimum cosine similarity to accept a face (measured on 2026-12-09: same person 0.71–0.98, other 0.52). */
export const FACE_MATCH_THRESHOLD = 0.65

/** Tracking frames are downscaled to this width; embedding frames use the full camera resolution. */
export const TRACKING_INPUT_WIDTH = 320

/**
 * Human's yaw sign → user's real right. Positive result of `yawDegrees` must mean
 * "the user turned to their own right". Flip to -1 if the test shows it reversed.
 */
export const YAW_RIGHT_SIGN = 1
// 15° (was 20°): phones held at arm's length gave smaller measured turns.
export const YAW_TURN_DEG = 15
export const YAW_CENTER_DEG = 8

// faceres (embedding) is loaded at start but only run on demand.
export const HUMAN_CONFIG: Partial<Config> = {
  modelBasePath: '/models/',
  backend: 'webgl',
  cacheSensitivity: 0, // re-run every frame: blink detection needs fresh landmarks
  filter: { enabled: true, equalization: false, flip: false, width: 0, height: 0 },
  face: {
    enabled: true,
    detector: { enabled: true, maxDetected: 1, minConfidence: 0.5, return: false, rotation: false },
    mesh: { enabled: true },
    iris: { enabled: true },
    description: { enabled: true },
    emotion: { enabled: false },
    antispoof: { enabled: false },
    liveness: { enabled: false },
    attention: { enabled: false },
    gear: { enabled: false },
  },
  body: { enabled: false },
  hand: { enabled: false },
  object: { enabled: false },
  gesture: { enabled: false },
  segmentation: { enabled: false },
}

// Human merges every detect() config into its own: always state both settings explicitly.
export const TRACKING_CONFIG: Partial<Config> = {
  filter: { width: TRACKING_INPUT_WIDTH, height: 0 },
  face: { description: { enabled: false } },
}

export const EMBEDDING_CONFIG: Partial<Config> = {
  filter: { width: 0, height: 0 },
  face: { description: { enabled: true } },
}

export type FaceBackend = 'webgl' | 'humangl' | 'wasm' | 'cpu'

/**
 * Library + models, not warmed up. `backend` overrides the default (for diagnosis, e.g. ?backend=humangl).
 * Human only logs a model that failed to download: checked here, so that it is reported and retried.
 */
export async function loadHumanModels(backend?: FaceBackend, onLibrary?: () => void): Promise<Human> {
  const { Human } = await import('@vladmandic/human')
  onLibrary?.()
  const human = new Human({ ...HUMAN_CONFIG, ...(backend ? { backend } : {}) })
  await human.load()
  const failed = human.models.stats().modelStats.filter((m) => !m.loaded)
  if (failed.length > 0) {
    human.reset() // otherwise the library keeps the broken model and a retry would get it again
    throw new Error(`models not loaded: ${failed.map((m) => m.name).join(', ')}`)
  }
  return human
}

export async function createHuman(backend?: FaceBackend): Promise<{ human: Human; loadMs: number }> {
  const start = performance.now()
  const human = await loadHumanModels(backend)
  await warmupHuman(human)
  return { human, loadMs: performance.now() - start }
}

export async function warmupHuman(human: Human): Promise<void> {
  await human.warmup()
}

/**
 * Eye openness (0 = closed), same landmarks as Human's blink gesture:
 * lid gap divided by the eye-region height, averaged over both eyes.
 */
export function eyeOpenness(face: FaceResult): number | null {
  const m = face.mesh
  if (!m || m.length < 468) return null
  const ratio = (a: number, b: number, c: number, d: number) =>
    Math.abs(m[a][1] - m[b][1]) / Math.max(1e-6, Math.abs(m[c][1] - m[d][1]))
  const left = ratio(374, 386, 443, 450)
  const right = ratio(145, 159, 223, 230)
  return (left + right) / 2
}

/** Head yaw in degrees, positive = user's real right (independent of the mirrored preview). */
export function yawDegrees(face: FaceResult): number | null {
  const yaw = face.rotation?.angle?.yaw
  if (yaw === undefined || Number.isNaN(yaw)) return null
  return (yaw * 180 * YAW_RIGHT_SIGN) / Math.PI
}

/** Cosine similarity, the measure pgvector will use (1 - cosine distance). */
export function cosineSimilarity(a: number[], b: number[]): number {
  let dot = 0
  let na = 0
  let nb = 0
  for (let i = 0; i < a.length; i++) {
    dot += a[i] * b[i]
    na += a[i] * a[i]
    nb += b[i] * b[i]
  }
  return dot / (Math.sqrt(na) * Math.sqrt(nb) || 1)
}
