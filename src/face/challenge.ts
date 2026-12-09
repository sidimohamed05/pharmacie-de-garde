import { YAW_CENTER_DEG, YAW_TURN_DEG } from './face'

export type Challenge = 'right' | 'left' | 'blink' | 'look'

const POOL: Challenge[] = ['right', 'left', 'blink', 'look']
export const CHALLENGE_COUNT = 3
// 8 s (was 5 s) and 2 frames (was 3): phones analyse fewer frames per second.
export const CHALLENGE_TIMEOUT_MS = 8000
export const RETRY_DELAY_MS = 1500
/** Consecutive frames the pose must hold (blink counts once). */
export const HOLD_FRAMES = 2

/** Random sequence of distinct challenges. */
export function randomSequence(count = CHALLENGE_COUNT): Challenge[] {
  const pool = [...POOL]
  for (let i = pool.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1))
    ;[pool[i], pool[j]] = [pool[j], pool[i]]
  }
  return pool.slice(0, count)
}

/** Whether the current frame satisfies the challenge. */
export function isMet(challenge: Challenge, yaw: number | null, blinked: boolean): boolean {
  switch (challenge) {
    case 'right':
      return yaw !== null && yaw >= YAW_TURN_DEG
    case 'left':
      return yaw !== null && yaw <= -YAW_TURN_DEG
    case 'look':
      return yaw !== null && Math.abs(yaw) <= YAW_CENTER_DEG
    case 'blink':
      return blinked
  }
}

export function framesNeeded(challenge: Challenge): number {
  return challenge === 'blink' ? 1 : HOLD_FRAMES
}
