import type { ReactNode } from 'react'
import { Ltr, Num } from '../components/Numbers'
import type { FaceDebug } from './useFaceSession'

function Row({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-line py-1 last:border-b-0">
      <dt className="text-fg-muted">{label}</dt>
      <dd className="text-end font-medium">{children}</dd>
    </div>
  )
}

const dec = (n: number) => ({ minimumFractionDigits: n, maximumFractionDigits: n })

/** Diagnosis panel shown with ?debug=1 (technical, English labels on purpose). */
export function FaceDebugPanel({ debug }: { debug: FaceDebug | null }) {
  if (!debug) return <p className="text-xs text-fg-muted">debug: waiting for the first frames…</p>
  const size = ([w, h]: [number, number]) => (
    <Ltr>
      <Num value={w} /> × <Num value={h} />
    </Ltr>
  )
  return (
    <section dir="ltr" className="rounded-lg border border-line bg-surface p-3 text-xs">
      <h2 className="mb-1 font-semibold">Face debug</h2>
      <dl>
        <Row label="backend">{debug.backend}</Row>
        <Row label="FPS">
          <Num value={debug.fps} options={dec(1)} />
        </Row>
        <Row label="detect (ms)">
          <Num value={debug.detectMs} options={dec(0)} />
        </Row>
        <Row label="video">{size(debug.video)}</Row>
        <Row label="analysed input">{size(debug.input)}</Row>
        <Row label="face">
          {debug.faceFound ? 'yes' : 'no'}
          {debug.faceScore !== null && (
            <>
              {' '}
              (<Num value={debug.faceScore} options={dec(2)} />)
            </>
          )}
        </Row>
        <Row label="mesh points">
          <Num value={debug.meshPoints} />
        </Row>
        <Row label="yaw (°)">{debug.yaw === null ? 'null' : <Num value={debug.yaw} options={dec(1)} />}</Row>
        <Row label="eye openness / baseline">
          {debug.openness === null ? (
            'null'
          ) : (
            <>
              <Num value={debug.openness} options={dec(3)} /> / <Num value={debug.baseline ?? 0} options={dec(3)} />
            </>
          )}
        </Row>
        <Row label="blinks">
          <Num value={debug.blinks} />
        </Row>
        <Row label="run status">{debug.status}</Row>
        <Row label="challenge">{debug.challenge}</Row>
        <Row label="hold frames">
          <Num value={debug.holdFrames} />
        </Row>
        <Row label="last error">
          <span className="break-all text-closed">{debug.lastError ?? '—'}</span>
        </Row>
      </dl>
    </section>
  )
}
