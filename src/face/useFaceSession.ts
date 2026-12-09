import type { Human } from '@vladmandic/human'
import { useCallback, useEffect, useRef, useState } from 'react'
import { useI18n, type Lang } from '../i18n/context'
import { playCue, preloadCues } from '../lib/audio'
import { CHALLENGE_TIMEOUT_MS, RETRY_DELAY_MS, framesNeeded, isMet, randomSequence, type Challenge } from './challenge'
import { EMBEDDING_CONFIG, TRACKING_CONFIG, YAW_CENTER_DEG, createHuman, eyeOpenness, yawDegrees } from './face'

// Blink = eyes drop below CLOSE x baseline, then reopen above OPEN x baseline (values from the lab).
const CLOSE_FACTOR = 0.55
const OPEN_FACTOR = 0.8
const UI_REFRESH_MS = 200
/** Verify mode: after the challenge, the face must be roughly frontal for the embedding. */
const FRONTAL_MAX_YAW = YAW_CENTER_DEG * 2

/**
 * enroll: look / right / left in random order with a blink somewhere, one reference per head pose.
 * verify: one random challenge, then one frontal embedding.
 */
export type FaceMode = 'enroll' | 'verify'

export type FacePhase = 'idle' | 'loading' | 'challenge' | 'capturing' | 'done' | 'error'

export type FaceView = {
  phase: FacePhase
  error: 'camera' | 'models' | null
  current: Challenge | null
  step: number
  total: number
  secondsLeft: number
  failed: boolean
  faceFound: boolean
}

// Models are loaded once per page session and shared by every screen.
let humanPromise: Promise<Human> | null = null
function loadHuman(): Promise<Human> {
  humanPromise ??= createHuman()
    .then(({ human }) => human)
    .catch((error) => {
      humanPromise = null
      throw error
    })
  return humanPromise
}

function enrollSequence(): Challenge[] {
  const poses = randomSequence(4).filter((c) => c !== 'blink') // look, right, left (shuffled)
  const at = Math.floor(Math.random() * (poses.length + 1))
  return [...poses.slice(0, at), 'blink', ...poses.slice(at)]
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
  canvas.width = video.videoWidth
  canvas.height = video.videoHeight
  const ctx = canvas.getContext('2d')
  if (!ctx) return
  ctx.clearRect(0, 0, canvas.width, canvas.height)
  if (!boxRaw) return
  // boxRaw is normalized (0..1), so it is independent of the downscaled tracking input.
  const [x, y, w, h] = boxRaw
  ctx.strokeStyle = getComputedStyle(document.documentElement).getPropertyValue('--color-accent')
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
}

/** Camera + liveness challenge + embeddings, with voice cues. The video is mirrored by the view. */
export function useFaceSession(mode: FaceMode, onDone: (embeddings: number[][]) => void) {
  const { lang } = useI18n()
  const videoRef = useRef<HTMLVideoElement>(null)
  const canvasRef = useRef<HTMLCanvasElement>(null)
  const runningRef = useRef(false)
  const langRef = useRef<Lang>(lang)
  const onDoneRef = useRef(onDone)
  const [view, setView] = useState<FaceView>(INITIAL_VIEW)

  useEffect(() => {
    langRef.current = lang
    preloadCues(lang)
  }, [lang])
  useEffect(() => {
    onDoneRef.current = onDone
  }, [onDone])

  const stop = useCallback(() => {
    runningRef.current = false
    const video = videoRef.current
    const stream = video?.srcObject as MediaStream | null
    stream?.getTracks().forEach((track) => track.stop())
    if (video) video.srcObject = null
  }, [])

  useEffect(() => stop, [stop])

  const start = useCallback(async () => {
    setView({ ...INITIAL_VIEW, phase: 'loading' })
    let human: Human
    try {
      human = await loadHuman()
    } catch (error) {
      console.error('[face] models', error)
      setView({ ...INITIAL_VIEW, phase: 'error', error: 'models' })
      return
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'user', width: { ideal: 640 }, height: { ideal: 480 } },
        audio: false,
      })
      const video = videoRef.current
      if (!video) {
        stream.getTracks().forEach((track) => track.stop())
        return
      }
      video.srcObject = stream
      await video.play()
    } catch (error) {
      console.error('[face] camera', error)
      setView({ ...INITIAL_VIEW, phase: 'error', error: 'camera' })
      return
    }

    runningRef.current = true
    const blink = { closed: false, baseline: null as number | null, count: 0 }
    const embeddings: number[][] = []
    let wantEmbedding = 0 // pending captures, run on the next full-resolution frame
    let lastUi = 0

    const newRun = (now: number): Run => {
      const sequence = mode === 'enroll' ? enrollSequence() : randomSequence(1)
      embeddings.length = 0
      wantEmbedding = 0
      void playCue(langRef.current, sequence[0])
      return { sequence, index: 0, startedAt: now, holdFrames: 0, blinksAtStart: blink.count, status: 'running', restartAt: 0 }
    }
    let run = newRun(performance.now())

    while (runningRef.current) {
      const capture = wantEmbedding > 0
      const result = await human.detect(videoRef.current!, capture ? EMBEDDING_CONFIG : TRACKING_CONFIG)
      if (!runningRef.current) break
      const face = result.face[0]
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

      if (run.status === 'failed' && now >= run.restartAt) {
        run = newRun(now)
      } else if (run.status === 'running') {
        const current = run.sequence[run.index]
        const blinked = blink.count > run.blinksAtStart
        run.holdFrames = face && isMet(current, yaw, blinked) ? run.holdFrames + 1 : 0
        if (run.holdFrames >= framesNeeded(current)) {
          // Enrollment keeps one reference per head pose (never on blink: eyes may be closed).
          if (mode === 'enroll' && current !== 'blink') wantEmbedding++
          run.index++
          if (run.index >= run.sequence.length) {
            run.status = 'capturing'
            void playCue(langRef.current, mode === 'verify' ? 'look' : 'success')
          } else {
            run.startedAt = now
            run.holdFrames = 0
            run.blinksAtStart = blink.count
            void playCue(langRef.current, run.sequence[run.index])
          }
        } else if (now - run.startedAt > CHALLENGE_TIMEOUT_MS) {
          run.status = 'failed'
          run.restartAt = now + RETRY_DELAY_MS
          void playCue(langRef.current, 'retry')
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
        if (mode === 'verify') void playCue(langRef.current, 'success')
        setView((v) => ({ ...v, phase: 'done', current: null, failed: false }))
        onDoneRef.current(embeddings.map((e) => [...e]))
        return
      }

      if (now - lastUi >= UI_REFRESH_MS) {
        lastUi = now
        setView({
          phase: run.status === 'capturing' ? 'capturing' : 'challenge',
          error: null,
          current: run.status === 'running' ? run.sequence[run.index] : null,
          step: Math.min(run.index + 1, run.sequence.length),
          total: run.sequence.length,
          secondsLeft: run.status === 'running' ? Math.max(0, (CHALLENGE_TIMEOUT_MS - (now - run.startedAt)) / 1000) : 0,
          failed: run.status === 'failed',
          faceFound: Boolean(face),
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
