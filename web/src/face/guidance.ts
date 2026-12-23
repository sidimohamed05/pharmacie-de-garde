import type { Human } from '@vladmandic/human'
import type { GuideKey } from '../lib/guide'
import type { Challenge } from './challenge'

type Face = Awaited<ReturnType<Human['detect']>>['face'][number]

/** Face width as a share of the frame: outside this range the face is too far or too close. */
const MIN_FACE_WIDTH = 0.28
const MAX_FACE_WIDTH = 0.8
/** Face centre further than this (share of the frame) from the middle: ask to centre it. */
const MAX_OFFSET = 0.2
/** Mean brightness (0-255) of the camera image under which the light is too weak. */
const MIN_BRIGHTNESS = 55
/** Under this confidence the face is probably partly hidden. */
const MIN_FACE_SCORE = 0.5

/** What to tell the user about their position, computed from the face already detected. null = fine. */
export function positionIssue(faces: Face[], brightness: number | null): GuideKey | null {
  if (faces.length > 1) return 'one_face'
  if (brightness !== null && brightness < MIN_BRIGHTNESS) return 'low_light'
  const face = faces[0]
  if (!face) return 'face_center'
  if ((face.faceScore ?? face.score ?? 1) < MIN_FACE_SCORE) return 'uncover_face'
  const [x, y, w, h] = face.boxRaw
  if (w < MIN_FACE_WIDTH) return 'face_closer'
  if (w > MAX_FACE_WIDTH) return 'face_farther'
  if (Math.abs(x + w / 2 - 0.5) > MAX_OFFSET || Math.abs(y + h / 2 - 0.5) > MAX_OFFSET) return 'face_center'
  return null
}

/** Recorded instruction of a head-pose challenge. */
export const CHALLENGE_GUIDE: Record<Challenge, GuideKey> = {
  right: 'turn_right',
  left: 'turn_left',
  look: 'look_straight',
  blink: 'blink',
}

const SAMPLE = { w: 32, h: 24 }
let sampler: HTMLCanvasElement | null = null

/** Mean brightness of the camera image (cheap: a 32 x 24 copy). null when it cannot be read. */
export function frameBrightness(video: HTMLVideoElement | null): number | null {
  if (!video || video.videoWidth === 0) return null
  try {
    sampler ??= Object.assign(document.createElement('canvas'), { width: SAMPLE.w, height: SAMPLE.h })
    const ctx = sampler.getContext('2d', { willReadFrequently: true })
    if (!ctx) return null
    ctx.drawImage(video, 0, 0, SAMPLE.w, SAMPLE.h)
    const { data } = ctx.getImageData(0, 0, SAMPLE.w, SAMPLE.h)
    let sum = 0
    for (let i = 0; i < data.length; i += 4) sum += 0.299 * data[i] + 0.587 * data[i + 1] + 0.114 * data[i + 2]
    return sum / (data.length / 4)
  } catch {
    return null
  }
}
