import type { Human } from '@vladmandic/human'
import {
  ArrowLeft,
  ArrowRight,
  Camera,
  CameraOff,
  CircleCheck,
  CircleX,
  Eye,
  RotateCcw,
  ScanFace,
  ShieldCheck,
  Trash2,
  UserCheck,
  type LucideIcon,
} from 'lucide-react'
import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react'
import { Num } from '../components/Numbers'
import { useI18n, type Lang } from '../i18n/context'
import { CHALLENGE_GUIDE } from '../face/guidance'
import { preloadGuide, say, type GuideKey } from '../lib/guide'
import {
  CHALLENGE_TIMEOUT_MS,
  RETRY_DELAY_MS,
  framesNeeded,
  isMet,
  randomSequence,
  type Challenge,
} from '../face/challenge'
import {
  EMBEDDING_CONFIG,
  FACE_MATCH_THRESHOLD,
  TRACKING_CONFIG,
  YAW_CENTER_DEG,
  YAW_TURN_DEG,
  cosineSimilarity,
  createHuman,
  eyeOpenness,
  yawDegrees,
} from '../face/face'

// Blink = eyes drop below CLOSE x baseline, then reopen above OPEN x baseline.
const CLOSE_FACTOR = 0.55
const OPEN_FACTOR = 0.8
const UI_REFRESH_MS = 250

type RefLabel = Challenge | 'manual'
type Reference = { label: RefLabel; embedding: number[] }
type Comparison = { label: RefLabel; cosine: number; similarity: number; accepted: boolean }

/** Work the loop must do on its next frame with the full-resolution embedding. */
type Pending = { kind: 'capture'; label: RefLabel } | { kind: 'compare' }

type ChallengeStatus = 'idle' | 'running' | 'passed' | 'failed'
type ChallengeState = {
  status: ChallengeStatus
  sequence: Challenge[]
  index: number
  startedAt: number
  holdFrames: number
  blinksAtStart: number
  restartAt: number
}

type Stats = {
  fps: number
  detectMs: number
  faceFound: boolean
  openness: number | null
  baseline: number | null
  yaw: number | null
  challenge: { status: ChallengeStatus; sequence: Challenge[]; index: number; secondsLeft: number }
}

const IDLE_CHALLENGE: ChallengeState = {
  status: 'idle',
  sequence: [],
  index: 0,
  startedAt: 0,
  holdFrames: 0,
  blinksAtStart: 0,
  restartAt: 0,
}

// Physical arrows: in the mirrored preview the user's right is the screen's right, in every language.
const CHALLENGE_ICON: Record<Challenge, { icon: LucideIcon; animation: string }> = {
  right: { icon: ArrowRight, animation: 'motion-safe:animate-nudge-right' },
  left: { icon: ArrowLeft, animation: 'motion-safe:animate-nudge-left' },
  blink: { icon: Eye, animation: 'motion-safe:animate-blink' },
  look: { icon: ScanFace, animation: 'motion-safe:animate-pulse' },
}

function Stat({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-edge py-1.5 last:border-b-0">
      <dt className="text-sm text-slate">{label}</dt>
      <dd className="text-sm font-medium">{children}</dd>
    </div>
  )
}

const buttonClass =
  'inline-flex items-center gap-2 rounded-control border border-edge bg-white px-3 py-2 text-sm font-medium text-navy hover:border-teal hover:bg-teal-soft disabled:cursor-not-allowed disabled:opacity-50'

export default function FaceLab() {
  const { t, lang } = useI18n()
  const videoRef = useRef<HTMLVideoElement>(null)
  const canvasRef = useRef<HTMLCanvasElement>(null)
  const humanRef = useRef<Human | null>(null)
  const runningRef = useRef(false)
  const langRef = useRef<Lang>(lang)
  const pendingRef = useRef<Pending[]>([])
  const referencesRef = useRef<Reference[]>([])
  const blinkRef = useRef({ closed: false, baseline: null as number | null, count: 0 })
  const challengeRef = useRef<ChallengeState>({ ...IDLE_CHALLENGE })
  const loggedSizeRef = useRef(false)

  const [loadMs, setLoadMs] = useState<number | null>(null)
  const [backend, setBackend] = useState('')
  const [cameraOn, setCameraOn] = useState(false)
  const [cameraError, setCameraError] = useState(false)
  const [embeddingSize, setEmbeddingSize] = useState<number | null>(null)
  const [stats, setStats] = useState<Stats>({
    fps: 0,
    detectMs: 0,
    faceFound: false,
    openness: null,
    baseline: null,
    yaw: null,
    challenge: { status: 'idle', sequence: [], index: 0, secondsLeft: 0 },
  })
  const [blinks, setBlinks] = useState(0)
  const [references, setReferences] = useState<RefLabel[]>([])
  const [comparisons, setComparisons] = useState<Comparison[]>([])

  const textsRef = useRef<Record<string, string>>(t.guide)
  useEffect(() => {
    langRef.current = lang
    textsRef.current = t.guide
  }, [lang, t])
  const speakCue = useCallback((key: GuideKey) => void say(langRef.current, key, textsRef.current[key] ?? ''), [])
  // The lab opens the camera on demand: files are fetched with it, not before.
  useEffect(() => {
    if (cameraOn) preloadGuide(langRef.current)
  }, [cameraOn])

  // Load models once.
  useEffect(() => {
    let cancelled = false
    createHuman().then(({ human, loadMs }) => {
      if (cancelled) return
      humanRef.current = human
      setLoadMs(loadMs)
      setBackend(human.tf.getBackend())
      console.info(`[face] models loaded in ${Math.round(loadMs)} ms, backend ${human.tf.getBackend()}`)
    })
    return () => {
      cancelled = true
    }
  }, [])

  const drawBox = useCallback((boxRaw: [number, number, number, number] | null) => {
    const canvas = canvasRef.current
    const video = videoRef.current
    if (!canvas || !video) return
    canvas.width = video.videoWidth
    canvas.height = video.videoHeight
    const ctx = canvas.getContext('2d')
    if (!ctx) return
    ctx.clearRect(0, 0, canvas.width, canvas.height)
    if (!boxRaw) return
    // boxRaw is normalized (0..1), so it is independent of the downscaled tracking input.
    const [x, y, w, h] = boxRaw
    ctx.strokeStyle = getComputedStyle(document.documentElement).getPropertyValue('--color-teal')
    ctx.lineWidth = 3
    ctx.strokeRect(x * canvas.width, y * canvas.height, w * canvas.width, h * canvas.height)
  }, [])

  const addReference = useCallback((label: RefLabel, embedding: number[]) => {
    referencesRef.current = [...referencesRef.current, { label, embedding: [...embedding] }]
    setReferences(referencesRef.current.map((r) => r.label))
  }, [])

  const compareWith = useCallback((human: Human, embedding: number[]) => {
    let best: Comparison | null = null
    for (const ref of referencesRef.current) {
      const cosine = cosineSimilarity(ref.embedding, embedding)
      if (!best || cosine > best.cosine) {
        best = {
          label: ref.label,
          cosine,
          similarity: human.match.similarity(ref.embedding, embedding),
          accepted: cosine >= FACE_MATCH_THRESHOLD,
        }
      }
    }
    if (!best) return
    console.info('[face] compare (best of %d refs)', referencesRef.current.length, best)
    setComparisons((list) => [best, ...list].slice(0, 10))
  }, [])

  const startSequence = useCallback((now: number) => {
    const sequence = randomSequence()
    challengeRef.current = {
      status: 'running',
      sequence,
      index: 0,
      startedAt: now,
      holdFrames: 0,
      blinksAtStart: blinkRef.current.count,
      restartAt: 0,
    }
    speakCue(CHALLENGE_GUIDE[sequence[0]])
  }, [speakCue])

  /** Advances the liveness challenge for one frame. */
  const stepChallenge = useCallback(
    (now: number, yaw: number | null, faceFound: boolean) => {
      const c = challengeRef.current
      if (c.status === 'failed' && now >= c.restartAt) {
        startSequence(now)
        return
      }
      if (c.status !== 'running') return

      const current = c.sequence[c.index]
      const blinked = blinkRef.current.count > c.blinksAtStart
      c.holdFrames = faceFound && isMet(current, yaw, blinked) ? c.holdFrames + 1 : 0

      if (c.holdFrames >= framesNeeded(current)) {
        // Keep one reference per successful head pose (not on blink: eyes may be closed).
        if (current !== 'blink') pendingRef.current.push({ kind: 'capture', label: current })
        c.index++
        if (c.index >= c.sequence.length) {
          c.status = 'passed'
          speakCue('success')
        } else {
          c.startedAt = now
          c.holdFrames = 0
          c.blinksAtStart = blinkRef.current.count
          speakCue(CHALLENGE_GUIDE[c.sequence[c.index]])
        }
      } else if (now - c.startedAt > CHALLENGE_TIMEOUT_MS) {
        c.status = 'failed'
        c.restartAt = now + RETRY_DELAY_MS
        speakCue('try_again')
      }
    },
    [startSequence, speakCue],
  )

  const loop = useCallback(async () => {
    const human = humanRef.current
    const video = videoRef.current
    if (!human || !video) return
    let frames = 0
    let windowStart = performance.now()
    let lastUi = 0
    let fps = 0
    let detectMs = 0

    while (runningRef.current) {
      // faceres only runs when a capture/compare is waiting, on the full-resolution frame.
      const pending = pendingRef.current.splice(0)
      const t0 = performance.now()
      const result = await human.detect(video, pending.length ? EMBEDDING_CONFIG : TRACKING_CONFIG)
      const elapsed = performance.now() - t0
      if (!pending.length) detectMs = detectMs ? detectMs * 0.9 + elapsed * 0.1 : elapsed

      const face = result.face[0]
      drawBox(face ? face.boxRaw : null)

      if (pending.length) {
        const embedding = face?.embedding?.length ? face.embedding : null
        if (embedding) {
          if (!loggedSizeRef.current) {
            loggedSizeRef.current = true
            console.info(`[face] embedding size N = ${embedding.length}`)
          }
          setEmbeddingSize(embedding.length)
          for (const job of pending) {
            if (job.kind === 'capture') addReference(job.label, embedding)
            else compareWith(human, embedding)
          }
        } else {
          // No face on this frame: try again on the next one.
          pendingRef.current.unshift(...pending)
        }
      }

      // Blink detection with an adaptive baseline (open-eye level of this person).
      const openness = face ? eyeOpenness(face) : null
      const blink = blinkRef.current
      if (openness !== null) {
        if (blink.baseline === null) blink.baseline = openness
        if (!blink.closed) {
          blink.baseline = blink.baseline * 0.95 + openness * 0.05
          if (openness < blink.baseline * CLOSE_FACTOR) blink.closed = true
        } else if (openness > blink.baseline * OPEN_FACTOR) {
          blink.closed = false
          blink.count++
          setBlinks(blink.count)
        }
      }

      const yaw = face ? yawDegrees(face) : null
      const now = performance.now()
      stepChallenge(now, yaw, Boolean(face))

      // FPS over a 1 s window
      frames++
      if (now - windowStart >= 1000) {
        fps = (frames * 1000) / (now - windowStart)
        frames = 0
        windowStart = now
      }

      if (now - lastUi >= UI_REFRESH_MS) {
        lastUi = now
        const c = challengeRef.current
        setStats({
          fps,
          detectMs,
          faceFound: Boolean(face),
          openness,
          baseline: blink.baseline,
          yaw,
          challenge: {
            status: c.status,
            sequence: c.sequence,
            index: c.index,
            secondsLeft: Math.max(0, (CHALLENGE_TIMEOUT_MS - (now - c.startedAt)) / 1000),
          },
        })
      }

      await new Promise(requestAnimationFrame)
    }
    drawBox(null)
  }, [addReference, compareWith, drawBox, stepChallenge])

  const stopCamera = useCallback(() => {
    runningRef.current = false
    challengeRef.current = { ...IDLE_CHALLENGE }
    pendingRef.current = []
    const video = videoRef.current
    const stream = video?.srcObject as MediaStream | null
    stream?.getTracks().forEach((track) => track.stop())
    if (video) video.srcObject = null
    setCameraOn(false)
  }, [])

  const startCamera = async () => {
    setCameraError(false)
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'user', width: { ideal: 640 }, height: { ideal: 480 } },
        audio: false,
      })
      const video = videoRef.current
      if (!video) return
      video.srcObject = stream
      await video.play()
      blinkRef.current = { closed: false, baseline: null, count: 0 }
      setBlinks(0)
      runningRef.current = true
      setCameraOn(true)
      void loop()
    } catch (error) {
      console.error('[face] camera error', error)
      setCameraError(true)
    }
  }

  useEffect(() => stopCamera, [stopCamera])

  const toggleChallenge = () => {
    if (challengeRef.current.status === 'running' || challengeRef.current.status === 'failed') {
      challengeRef.current = { ...IDLE_CHALLENGE }
    } else {
      startSequence(performance.now())
    }
  }

  const clearReferences = () => {
    referencesRef.current = []
    setReferences([])
    setComparisons([])
  }

  const resetBlinks = () => {
    blinkRef.current.count = 0
    setBlinks(0)
  }

  const loaded = loadMs !== null
  const challenge = stats.challenge
  const challengeActive = challenge.status === 'running' || challenge.status === 'failed'
  const currentChallenge = challenge.status === 'running' ? challenge.sequence[challenge.index] : null
  const percent = { maximumFractionDigits: 1, style: 'percent' } as const
  const decimals = { minimumFractionDigits: 3, maximumFractionDigits: 3 } as const
  const oneDecimal = { minimumFractionDigits: 1, maximumFractionDigits: 1 } as const

  const yawDirection =
    stats.yaw === null
      ? null
      : stats.yaw >= YAW_TURN_DEG
        ? t.face.direction.right
        : stats.yaw <= -YAW_TURN_DEG
          ? t.face.direction.left
          : Math.abs(stats.yaw) <= YAW_CENTER_DEG
            ? t.face.direction.center
            : null

  const labelOf = (label: RefLabel): string => {
    if (label === 'manual') return t.face.manual
    if (label === 'look') return t.face.direction.center
    if (label === 'blink') return t.face.challenges.blink
    return t.face.direction[label]
  }

  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-4 p-4">
      <h1 className="text-lg font-semibold">{t.face.title}</h1>

      <div className="flex flex-wrap gap-2">
        {cameraOn ? (
          <button type="button" className={buttonClass} onClick={stopCamera}>
            <CameraOff size={16} aria-hidden="true" />
            {t.face.stopCamera}
          </button>
        ) : (
          <button type="button" className={buttonClass} onClick={startCamera} disabled={!loaded}>
            <Camera size={16} aria-hidden="true" />
            {loaded ? t.face.startCamera : t.face.loadingModels}
          </button>
        )}
        <button type="button" className={buttonClass} onClick={toggleChallenge} disabled={!cameraOn}>
          <ShieldCheck size={16} aria-hidden="true" />
          {challengeActive ? t.face.stopChallenge : t.face.startChallenge}
        </button>
        <button
          type="button"
          className={buttonClass}
          onClick={() => pendingRef.current.push({ kind: 'capture', label: 'manual' })}
          disabled={!cameraOn}
        >
          <ScanFace size={16} aria-hidden="true" />
          {t.face.captureReference}
        </button>
        <button
          type="button"
          className={buttonClass}
          onClick={() => pendingRef.current.push({ kind: 'compare' })}
          disabled={!cameraOn || references.length === 0}
        >
          <UserCheck size={16} aria-hidden="true" />
          {t.face.compare}
        </button>
      </div>

      {cameraError && <p className="text-sm text-danger">{t.face.cameraError}</p>}

      <div className="grid gap-4 md:grid-cols-[3fr_2fr]">
        <div className="relative aspect-[4/3] overflow-hidden rounded-card border border-edge bg-navy">
          {/* Mirrored like a selfie; video and canvas share the same transform. */}
          <video ref={videoRef} playsInline muted className="absolute inset-0 h-full w-full -scale-x-100 object-cover" />
          <canvas ref={canvasRef} className="absolute inset-0 h-full w-full -scale-x-100 object-cover" />

          {challenge.status !== 'idle' && (
            <div className="absolute inset-x-0 bottom-0 flex items-center gap-3 border-t border-edge bg-white px-4 py-3">
              {currentChallenge && (() => {
                const { icon: Icon, animation } = CHALLENGE_ICON[currentChallenge]
                return <Icon size={32} strokeWidth={2} aria-hidden="true" className={`shrink-0 text-teal ${animation}`} />
              })()}
              {challenge.status === 'passed' && <CircleCheck size={32} aria-hidden="true" className="shrink-0 text-teal-dark" />}
              {challenge.status === 'failed' && <RotateCcw size={32} aria-hidden="true" className="shrink-0 text-warn-ink" />}

              <div className="min-w-0 flex-1">
                <p className="font-semibold">
                  {currentChallenge && t.face.challenges[currentChallenge]}
                  {challenge.status === 'passed' && <span className="text-teal-dark">{t.face.challengePassed}</span>}
                  {challenge.status === 'failed' && <span className="text-warn-ink">{t.face.challengeFailed}</span>}
                </p>
                {currentChallenge && (
                  <p className="text-sm text-slate">
                    {t.face.challengeStep} <Num value={challenge.index + 1} /> / <Num value={challenge.sequence.length} /> ·{' '}
                    <Num value={challenge.secondsLeft} options={oneDecimal} /> {t.face.secondsLeft}
                  </p>
                )}
              </div>
            </div>
          )}
        </div>

        <section className="rounded-card border border-edge bg-white p-4">
          <dl>
            <Stat label={t.face.modelsLoaded}>
              {loaded ? (
                <>
                  <Num value={loadMs} options={{ maximumFractionDigits: 0 }} /> {t.face.ms}
                </>
              ) : (
                '—'
              )}
            </Stat>
            <Stat label={t.face.backend}>{backend || '—'}</Stat>
            <Stat label={t.face.fps}>
              <Num value={stats.fps} options={oneDecimal} />
            </Stat>
            <Stat label={t.face.detectMs}>
              <Num value={stats.detectMs} options={{ maximumFractionDigits: 0 }} /> {t.face.ms}
            </Stat>
            <Stat label={t.face.embeddingSize}>{embeddingSize !== null ? <Num value={embeddingSize} /> : '—'}</Stat>
            <Stat label={cameraOn && stats.faceFound ? t.face.faceFound : t.face.noFace}>
              <ScanFace size={16} aria-hidden="true" className={stats.faceFound ? 'text-teal' : 'text-slate'} />
            </Stat>
            <Stat label={t.face.yaw}>
              {stats.yaw !== null ? (
                <>
                  <Num value={stats.yaw} options={oneDecimal} />°{yawDirection && <> · {yawDirection}</>}
                </>
              ) : (
                '—'
              )}
            </Stat>
            <Stat label={t.face.eyeOpenness}>
              {stats.openness !== null && stats.baseline !== null ? (
                <>
                  <Num value={stats.openness} options={decimals} /> / <Num value={stats.baseline} options={decimals} />
                </>
              ) : (
                '—'
              )}
            </Stat>
            <Stat label={t.face.blinks}>
              <span className="inline-flex items-center gap-2">
                <Eye size={16} aria-hidden="true" className="text-teal" />
                <span className="text-lg font-semibold">
                  <Num value={blinks} />
                </span>
                <button type="button" className="text-xs text-navy underline" onClick={resetBlinks}>
                  {t.face.resetBlinks}
                </button>
              </span>
            </Stat>
          </dl>
        </section>
      </div>

      <section className="rounded-card border border-edge bg-white p-4">
        <div className="mb-2 flex items-center justify-between gap-3">
          <h2 className="text-sm font-semibold text-slate">
            {t.face.references} (<Num value={references.length} />)
          </h2>
          <button
            type="button"
            className="inline-flex items-center gap-1 text-xs text-navy underline disabled:opacity-50"
            onClick={clearReferences}
            disabled={references.length === 0}
          >
            <Trash2 size={14} aria-hidden="true" />
            {t.face.clearReferences}
          </button>
        </div>
        {references.length > 0 ? (
          <ul className="flex flex-wrap gap-2">
            {references.map((label, i) => (
              <li key={i} className="rounded-control border border-teal bg-teal-soft px-2 py-0.5 text-xs text-navy">
                <Num value={i + 1} /> · {labelOf(label)}
              </li>
            ))}
          </ul>
        ) : (
          <p className="text-sm text-slate">{t.face.noReference}</p>
        )}
      </section>

      <section className="rounded-card border border-edge bg-white p-4">
        <h2 className="mb-2 text-sm font-semibold text-slate">
          {t.face.history} · {t.face.threshold} <Num value={FACE_MATCH_THRESHOLD} options={{ minimumFractionDigits: 2 }} />
        </h2>
        {comparisons.length > 0 && (
          <table className="w-full text-sm">
            <thead>
              <tr className="text-slate">
                <th className="py-1 text-start font-normal">#</th>
                <th className="py-1 text-start font-normal">{t.face.bestReference}</th>
                <th className="py-1 text-end font-normal">{t.face.cosine}</th>
                <th className="py-1 text-end font-normal">{t.face.similarity}</th>
                <th className="py-1 text-end font-normal">{t.face.verdict}</th>
              </tr>
            </thead>
            <tbody>
              {comparisons.map((c, i) => (
                <tr key={comparisons.length - i} className="border-t border-edge">
                  <td className="py-1">
                    <Num value={comparisons.length - i} />
                  </td>
                  <td className="py-1">{labelOf(c.label)}</td>
                  <td className="py-1 text-end">
                    <Num value={c.cosine} options={decimals} />
                  </td>
                  <td className="py-1 text-end">
                    <Num value={c.similarity} options={percent} />
                  </td>
                  <td className="py-1 text-end">
                    <span className={`inline-flex items-center gap-1 font-medium ${c.accepted ? 'text-teal-dark' : 'text-danger'}`}>
                      {c.accepted ? <CircleCheck size={14} aria-hidden="true" /> : <CircleX size={14} aria-hidden="true" />}
                      {c.accepted ? t.face.accepted : t.face.rejected}
                    </span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </main>
  )
}
