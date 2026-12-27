// One face engine per page session, shared by the preload and every face screen.
import type { Human } from '@vladmandic/human'
import { loadHumanModels, warmupHuman, type FaceBackend } from './face'
import { LOAD_STALE_MS, loadProgress, type LoadStage } from './loading'

type Engine = {
  backend: FaceBackend | undefined
  startedAt: number
  stage: LoadStage
  files: Set<string>
  models: Promise<Human>
  ready?: Promise<Human>
}

let engine: Engine | null = null
const listeners = new Set<(progress: number) => void>()

function emit(target: Engine) {
  if (target !== engine) return
  const progress = loadProgress(target.stage, target.files)
  listeners.forEach((listener) => listener(progress))
}

/** Calls `listener` with 0..1, now and at each step. */
export function onFaceProgress(listener: (progress: number) => void): () => void {
  listeners.add(listener)
  if (engine) listener(loadProgress(engine.stage, engine.files))
  return () => void listeners.delete(listener)
}

/** Records each model file as the browser finishes receiving it. */
function watchFiles(target: Engine): () => void {
  if (typeof PerformanceObserver === 'undefined') return () => {}
  const observer = new PerformanceObserver((list) => {
    for (const entry of list.getEntries()) {
      const name = entry.name.split('?')[0]
      if (name.includes('/models/') && name.endsWith('.bin')) target.files.add(name.slice(name.lastIndexOf('/') + 1))
    }
    emit(target)
  })
  observer.observe({ type: 'resource' })
  return () => observer.disconnect()
}

function current(backend: FaceBackend | undefined): Engine {
  if (engine && engine.backend === backend) return engine
  const next = { backend, startedAt: performance.now(), stage: 'library', files: new Set<string>() } as Engine
  engine = next
  const unwatch = watchFiles(next)
  next.models = loadHumanModels(backend, () => {
    next.stage = 'models'
    emit(next)
  })
    .catch((error) => {
      if (engine === next) engine = null // the next attempt starts again
      throw error
    })
    .finally(unwatch)
  emit(next)
  return next
}

/** Downloads the library and the models, without the heavy first run (it would freeze the page in use). */
export function preloadFaceModels(): void {
  current(undefined).models.catch((error) => console.error('[face] preload', error))
}

/** Models loaded and warmed up: ready to detect. */
export function loadFaceEngine(backend?: FaceBackend): Promise<Human> {
  const target = current(backend)
  target.ready ??= target.models
    .then(async (human) => {
      target.stage = 'warmup'
      emit(target)
      await warmupHuman(human)
      target.stage = 'ready'
      emit(target)
      return human
    })
    .catch((error) => {
      if (engine === target) engine = null
      throw error
    })
  return target.ready
}

/** Before a retry: forgets a load that has been running for too long, so that it starts again. */
export function dropStalledFaceLoad(): void {
  if (engine && engine.stage !== 'ready' && performance.now() - engine.startedAt > LOAD_STALE_MS) engine = null
}
