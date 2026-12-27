import type { Config, Human } from '@vladmandic/human'
import { useCallback, useEffect, useRef, useState } from 'react'
import { useI18n, type Lang } from '../i18n/context'
import { preloadGuide, say, stopGuide, type GuideKey } from '../lib/guide'
import { CHALLENGE_TIMEOUT_MS, RETRY_DELAY_MS, framesNeeded, isMet, randomSequence, type Challenge } from './challenge'
import { CHALLENGE_GUIDE, frameBrightness, positionIssue } from './guidance'
import { dropStalledFaceLoad, loadFaceEngine, onFaceProgress } from './engine'
import { LOAD_SLOW_MS } from './loading'
import { EMBEDDING_CONFIG, TRACKING_CONFIG, YAW_CENTER_DEG, eyeOpenness, yawDegrees, type FaceBackend } from './face'

// Blink = eyes drop below CLOSE x baseline, then reopen above OPEN x baseline (values from the lab).
const CLOSE_FACTOR = 0.55
const OPEN_FACTOR = 0.8
const UI_REFRESH_MS = 200
/** Verify mode: after the challenge, the face must be roughly frontal for the embedding. */
const FRONTAL_MAX_YAW = YAW_CENTER_DEG * 2
/**
 * Tracking frames are downscaled so that their SHORTER side is this many pixels.
 * (A fixed 320 px width made a portrait phone frame, or a far face, too small for the mesh.)
 */
const TRACKING_SHORT_SIDE = 360

/**
 * enroll: look / right / left in random order, one reference per head pose (no blink: optional).
 * verify: one random challenge (blink included), then one frontal embedding.
 */
export type FaceMode = 'enroll' | 'verify'

export type FacePhase = 'idle' | 'loading' | 'challenge' | 'capturing' | 'done' | 'error'

/** Live numbers for the ?debug=1 panel. */
export type FaceDebug = {
  backend: string
  fps: number
  detectMs: number
  video: [number, number]
  input: [number, number]
  faceFound: boolean
  faceScore: number | null
  meshPoints: number
  yaw: number | null
  openness: number | null
  baseline: number | null
  blinks: number
  status: string
  challenge: string
  holdFrames: number
  lastError: string | null
}

export type FaceView = {
  phase: FacePhase
  error: 'camera' | 'models' | null
  current: Challenge | null
  step: number
  total: number
  secondsLeft: number
  failed: boolean
  faceFound: boolean
  /** Loading phase only: 0..1. */
  progress: number
  /** Loading phase only: it has taken too long, offer to retry (the load itself continues). */
  slow: boolean
  /** Position advice (too far, too dark…) shown large on screen while it lasts. */
  hint: GuideKey | null
  /** Width / height of the camera stream (portrait on phones), 0 until known. */
  aspect: number
  debug: FaceDebug | null
}

/** ?backend=webgl|humangl|wasm|cpu, for diagnosis on a device. */
function backendFromUrl(): FaceBackend | undefined {
  const value = new URLSearchParams(window.location.search).get('backend')
  return value === 'webgl' || value === 'humangl' || value === 'wasm' || value === 'cpu' ? value : undefined
}

function enrollSequence(): Challenge[] {
  return randomSequence(4).filter((c) => c !== 'blink') // look, right, left (shuffled)
}

type Run = {
  sequence: Challenge[]
  index: number
  startedAt: number
  holdFrames: number
  blinksAtStart: number
  status: 'running' | 'failed' | 'capturing' | 'done'
  restartAt: number
}

function drawBox(canvas: HTMLCanvasElement | null, video: HTMLVideoElement | null, boxRaw: [number, number, number, number] | null) {
  if (!canvas || !video) return
  if (canvas.width !== video.videoWidth) canvas.width = video.videoWidth
  if (canvas.height !== video.videoHeight) canvas.height = video.videoHeight
  const ctx = canvas.getContext('2d')
  if (!ctx) return
  ctx.clearRect(0, 0, canvas.width, canvas.height)
  if (!boxRaw) return
  // boxRaw is normalized (0..1), so it is independent of the downscaled tracking input.
  const [x, y, w, h] = boxRaw
  ctx.strokeStyle = getComputedStyle(document.documentElement).getPropertyValue('--color-teal')
  ctx.lineWidth = 3
  ctx.strokeRect(x * canvas.width, y * canvas.height, w * canvas.width, h * canvas.height)
}

const INITIAL_VIEW: FaceView = {
  phase: 'idle',
  error: null,
  current: null,
  step: 0,
  total: 0,
  secondsLeft: 0,
  failed: false,
  faceFound: false,
  progress: 0,
  slow: false,
  hint: null,
  aspect: 0,
  debug: null,
}

function errorText(error: unknown): string {
  return error instanceof Error ? `${error.name}: ${error.message}` : String(error)
}

/** Camera + liveness challenge + embeddings, with voice cues. The video is mirrored by the view. */
export function useFaceSession(mode: FaceMode, onDone: (embeddings: number[][]) => void) {
  const { lang, t } = useI18n()
  const videoRef = useRef<HTMLVideoElement>(null)
  const canvasRef = useRef<HTMLCanvasElement>(null)
  const runningRef = useRef(false)
  /** Bumped by every stop: an older start() still waiting must then give up. */
  const sessionRef = useRef(0)
  const langRef = useRef<Lang>(lang)
  const textsRef = useRef<Record<string, string>>(t.guide)
  const onDoneRef = useRef(onDone)
  const [view, setView] = useState<FaceView>(INITIAL_VIEW)

  useEffect(() => {
    langRef.current = lang
    textsRef.current = t.guide
  }, [lang, t])
  useEffect(() => {
    onDoneRef.current = onDone
  }, [onDone])

  const stop = useCallback(() => {
    sessionRef.current++
    runningRef.current = false
    stopGuide()
    const video = videoRef.current
    const stream = video?.srcObject as MediaStream | null
    stream?.getTracks().forEach((track) => track.stop())
    if (video) video.srcObject = null
  }, [])

  useEffect(() => stop, [stop])

  const start = useCallback(async () => {
    stop()
    const session = sessionRef.current
    const alive = () => session === sessionRef.current
    dropStalledFaceLoad()
    setView({ ...INITIAL_VIEW, phase: 'loading' })

    // The camera and the models start together: the person sees themselves while the models arrive.
    let loaded = false
    const unwatch = onFaceProgress((progress) => {
      if (alive()) setView((v) => (v.phase === 'loading' ? { ...v, progress } : v))
    })
    const slowTimer = window.setTimeout(() => {
      if (alive() && !loaded) setView((v) => (v.phase === 'loading' ? { ...v, slow: true } : v))
    }, LOAD_SLOW_MS)
    const done = () => {
      window.clearTimeout(slowTimer)
      unwatch()
    }
    const fail = (error: 'camera' | 'models', cause: unknown) => {
      done()
      if (!alive()) return
      console.error(`[face] ${error}`, cause)
      stop()
      setView({ ...INITIAL_VIEW, phase: 'error', error, debug: { ...emptyDebug(), lastError: errorText(cause) } })
    }

    const engine = loadFaceEngine(backendFromUrl()).then(
      (human) => {
        loaded = true
        return { human }
      },
      (error: unknown) => {
        fail('models', error)
        return null
      },
    )
    let videoW = 0
    let videoH = 0
    try {
      // No width/height constraints: each phone picks its natural front-camera size,
      // in the orientation the phone is held (portrait gives a tall stream).
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'user', width: { ideal: 640 } },
        audio: false,
      })
      const video = videoRef.current
      if (!alive() || !video) {
        stream.getTracks().forEach((track) => track.stop())
        done()
        return
      }
      video.srcObject = stream
      await video.play()
      videoW = video.videoWidth
      videoH = video.videoHeight
      if (alive() && videoW && videoH) setView((v) => ({ ...v, aspect: videoW / videoH }))
    } catch (error) {
      fail('camera', error)
      return
    }

    const result = await engine
    done()
    if (!result || !alive()) return
    const { human } = result

    runningRef.current = true
    preloadGuide(langRef.current) // files are fetched only when a camera opens
    const speak = (key: GuideKey) => void say(langRef.current, key, textsRef.current[key] ?? '')
    const backend = human.tf.getBackend()
    const blink = { closed: false, baseline: null as number | null, count: 0 }
    const embeddings: number[][] = []
    let wantEmbedding = 0 // pending captures, run on the next full-resolution frame
    let lastUi = 0
    let frames = 0
    let windowStart = performance.now()
    let fps = 0
    let detectMs = 0
    let lastError: string | null = null
    let brightness: number | null = null
    let brightnessAt = 0
    let issue: GuideKey | null = null
    let issueSince = 0
    let hint: GuideKey | null = null

    const trackingConfig = (): Partial<Config> => {
      const w = videoRef.current?.videoWidth || videoW
      const h = videoRef.current?.videoHeight || videoH
      const short = Math.min(w, h) || TRACKING_SHORT_SIDE
      const width = short <= TRACKING_SHORT_SIDE ? 0 : Math.round((w * TRACKING_SHORT_SIDE) / short)
      return { ...TRACKING_CONFIG, filter: { width, height: 0 } }
    }

    const newRun = (now: number): Run => {
      const sequence = mode === 'enroll' ? enrollSequence() : randomSequence(1)
      embeddings.length = 0
      wantEmbedding = 0
      speak(CHALLENGE_GUIDE[sequence[0]])
      return { sequence, index: 0, startedAt: now, holdFrames: 0, blinksAtStart: blink.count, status: 'running', restartAt: 0 }
    }
    let run = newRun(performance.now())

    while (runningRef.current) {
      const capture = wantEmbedding > 0
      const t0 = performance.now()
      let face: Awaited<ReturnType<Human['detect']>>['face'][number] | undefined
      let input: [number, number] = [0, 0]
      let faces: Awaited<ReturnType<Human['detect']>>['face'] = []
      try {
        const result = await human.detect(videoRef.current!, capture ? EMBEDDING_CONFIG : trackingConfig())
        face = result.face[0]
        faces = result.face
        input = [result.width, result.height]
        if (result.error) lastError = result.error
      } catch (error) {
        lastError = errorText(error)
        console.error('[face] detect', error)
      }
      if (!runningRef.current) break
      const elapsed = performance.now() - t0
      if (!capture) detectMs = detectMs ? detectMs * 0.9 + elapsed * 0.1 : elapsed
      drawBox(canvasRef.current, videoRef.current, face ? face.boxRaw : null)

      if (capture && face?.embedding?.length) {
        for (; wantEmbedding > 0; wantEmbedding--) embeddings.push([...face.embedding])
      }

      // Blink detection with an adaptive baseline (open-eye level of this person).
      const openness = face ? eyeOpenness(face) : null
      if (openness !== null) {
        if (blink.baseline === null) blink.baseline = openness
        if (!blink.closed) {
          blink.baseline = blink.baseline * 0.95 + openness * 0.05
          if (openness < blink.baseline * CLOSE_FACTOR) blink.closed = true
        } else if (openness > blink.baseline * OPEN_FACTOR) {
          blink.closed = false
          blink.count++
        }
      }

      const yaw = face ? yawDegrees(face) : null
      const now = performance.now()

      // Position advice, from the face already detected: only when the same problem lasts one second.
      if (run.status === 'running' || run.status === 'capturing') {
        if (now - brightnessAt > 1000) {
          brightnessAt = now
          brightness = frameBrightness(videoRef.current)
        }
        const found = positionIssue(faces, brightness)
        if (found !== issue) {
          issue = found
          issueSince = now
          hint = null
        } else if (issue && now - issueSince >= 1000) {
          hint = issue
          speak(issue)
        }
      } else {
        hint = null
      }

      if (run.status === 'failed' && now >= run.restartAt) {
        run = newRun(now)
      } else if (run.status === 'running') {
        const current = run.sequence[run.index]
        const blinked = blink.count > run.blinksAtStart
        run.holdFrames = face && isMet(current, yaw, blinked) ? run.holdFrames + 1 : 0
        if (run.holdFrames >= framesNeeded(current)) {
          // Enrollment keeps one reference per head pose.
          if (mode === 'enroll' && current !== 'blink') wantEmbedding++
          run.index++
          if (run.index >= run.sequence.length) {
            run.status = 'capturing'
            speak(mode === 'verify' ? 'hold_still' : 'success')
          } else {
            run.startedAt = now
            run.holdFrames = 0
            run.blinksAtStart = blink.count
            speak(CHALLENGE_GUIDE[run.sequence[run.index]])
          }
        } else if (now - run.startedAt > CHALLENGE_TIMEOUT_MS) {
          run.status = 'failed'
          run.restartAt = now + RETRY_DELAY_MS
          speak('try_again')
        }
      } else if (run.status === 'capturing') {
        if (mode === 'verify') {
          if (embeddings.length > 0) run.status = 'done'
          else if (wantEmbedding === 0 && face && yaw !== null && Math.abs(yaw) <= FRONTAL_MAX_YAW) wantEmbedding = 1
        } else if (wantEmbedding === 0) {
          run.status = 'done'
        }
      }

      if (run.status === 'done') {
        stop()
        drawBox(canvasRef.current, videoRef.current, null)
        speak('success')
        setView((v) => ({ ...v, phase: 'done', current: null, failed: false }))
        onDoneRef.current(embeddings.map((e) => [...e]))
        return
      }

      frames++
      if (now - windowStart >= 1000) {
        fps = (frames * 1000) / (now - windowStart)
        frames = 0
        windowStart = now
      }

      if (now - lastUi >= UI_REFRESH_MS) {
        lastUi = now
        const video = videoRef.current
        const vw = video?.videoWidth ?? 0
        const vh = video?.videoHeight ?? 0
        setView({
          phase: run.status === 'capturing' ? 'capturing' : 'challenge',
          error: null,
          current: run.status === 'running' ? run.sequence[run.index] : null,
          step: Math.min(run.index + 1, run.sequence.length),
          total: run.sequence.length,
          secondsLeft: run.status === 'running' ? Math.max(0, (CHALLENGE_TIMEOUT_MS - (now - run.startedAt)) / 1000) : 0,
          failed: run.status === 'failed',
          faceFound: Boolean(face),
          progress: 1,
          slow: false,
          hint,
          aspect: vw && vh ? vw / vh : 0,
          debug: {
            backend,
            fps,
            detectMs,
            video: [vw, vh],
            input,
            faceFound: Boolean(face),
            faceScore: face ? face.faceScore ?? face.score : null,
            meshPoints: face?.mesh?.length ?? 0,
            yaw,
            openness,
            baseline: blink.baseline,
            blinks: blink.count,
            status: run.status,
            challenge: run.status === 'running' ? `${run.sequence[run.index]} (${run.index + 1}/${run.sequence.length})` : '—',
            holdFrames: run.holdFrames,
            lastError,
          },
        })
      }
      await new Promise(requestAnimationFrame)
    }
    drawBox(canvasRef.current, videoRef.current, null)
  }, [mode, stop])

  const cancel = useCallback(() => {
    stop()
    setView(INITIAL_VIEW)
  }, [stop])

  return { videoRef, canvasRef, view, start, cancel }
}

function emptyDebug(): FaceDebug {
  return {
    backend: '—',
    fps: 0,
    detectMs: 0,
    video: [0, 0],
    input: [0, 0],
    faceFound: false,
    faceScore: null,
    meshPoints: 0,
    yaw: null,
    openness: null,
    baseline: null,
    blinks: 0,
    status: '—',
    challenge: '—',
    holdFrames: 0,
    lastError: null,
  }
}
