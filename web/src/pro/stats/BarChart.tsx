import { useId, useState, type ReactNode } from 'react'

export type Bar = {
  key: string
  value: number
  /** Under the axis (only a few bars show it, see `tickEvery`). */
  tick: ReactNode
  /** Tooltip and table view: « Mon 21 Dec », « 14:00 ». */
  label: ReactNode
  /** Tooltip and table view: the value written out (money, boxes…). */
  valueText: ReactNode
}

/**
 * One series of vertical bars, plain SVG (no chart library). Time runs left to right in every
 * language, like the numbers. Bars: teal-dark (teal alone is too light on white), 4 px rounded
 * tops on the baseline, 2 px gaps. A tooltip on hover / focus / touch; a table for screen readers.
 */
export function BarChart({ bars, caption, tickEvery, height = 150 }: { bars: Bar[]; caption: string; tickEvery: number; height?: number }) {
  const id = useId()
  const [active, setActive] = useState<number | null>(null)
  const max = Math.max(0, ...bars.map((b) => b.value))
  const n = Math.max(bars.length, 1)
  const slot = 100 / n
  const gap = Math.min(slot * 0.25, 1.2)
  const shown = active === null ? null : bars[active]

  return (
    <figure className="flex flex-col gap-2" aria-labelledby={`${id}-c`}>
      <figcaption id={`${id}-c`} className="sr-only">
        {caption}
      </figcaption>
      <div dir="ltr" className="relative" style={{ height }} onMouseLeave={() => setActive(null)}>
        {/* Recessive grid: baseline and middle line. */}
        <div aria-hidden="true" className="absolute inset-x-0 bottom-0 border-t border-edge" />
        <div aria-hidden="true" className="absolute inset-x-0 top-1/2 border-t border-dashed border-edge/70" />
        <svg viewBox={`0 0 100 ${height}`} preserveAspectRatio="none" className="absolute inset-0 size-full" aria-hidden="true">
          {bars.map((b, i) => {
            const h = max > 0 ? Math.max((b.value / max) * (height - 8), b.value > 0 ? 3 : 0) : 0
            const x = i * slot + gap / 2
            const w = Math.max(slot - gap, 0.2)
            return (
              <g key={b.key}>
                {h > 0 && (
                  <path
                    d={roundedTop(x, height - h, w, h, Math.min(4, h))}
                    className={active === null || active === i ? 'fill-teal-dark' : 'fill-teal-dark/45'}
                    vectorEffect="non-scaling-stroke"
                  />
                )}
              </g>
            )
          })}
        </svg>
        {/* Hit areas: the whole column, larger than the bar. */}
        <div className="absolute inset-0 flex">
          {bars.map((b, i) => (
            <button
              key={b.key}
              type="button"
              tabIndex={-1}
              aria-hidden="true"
              className="h-full flex-1 cursor-default focus:outline-none"
              onMouseEnter={() => setActive(i)}
              onFocus={() => setActive(i)}
              onClick={() => setActive(active === i ? null : i)}
            />
          ))}
        </div>
        {shown && active !== null && (
          <div
            role="status"
            className="pointer-events-none absolute -top-2 z-10 -translate-y-full rounded-control bg-navy px-2.5 py-1.5 text-xs whitespace-nowrap text-white shadow-float"
            style={{ left: `${Math.min(Math.max((active + 0.5) * slot, 12), 88)}%`, transform: 'translate(-50%, -100%)' }}
          >
            <span className="block text-on-navy-muted">{shown.label}</span>
            <span className="font-bold">{shown.valueText}</span>
          </div>
        )}
      </div>
      <div dir="ltr" aria-hidden="true" className="relative h-4 text-[11px] text-slate">
        {bars.map((b, i) =>
          i % tickEvery === 0 || i === bars.length - 1 ? (
            <span key={b.key} className="absolute -translate-x-1/2 whitespace-nowrap" style={{ left: `${(i + 0.5) * slot}%` }}>
              {/* The last tick, unless it would touch the previous one. */}
              {i % tickEvery !== 0 && i % tickEvery < tickEvery * 0.75 ? null : b.tick}
            </span>
          ) : null,
        )}
      </div>
      <table className="sr-only">
        <caption>{caption}</caption>
        <tbody>
          {bars.map((b) => (
            <tr key={b.key}>
              <th scope="row">{b.label}</th>
              <td>{b.valueText}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </figure>
  )
}

/** Bar with rounded top corners only (data end), square on the baseline. */
function roundedTop(x: number, y: number, w: number, h: number, r: number): string {
  const rx = Math.min(r * 0.25, w / 2) // the viewBox is stretched horizontally: keep the corner visually round
  return `M${x},${y + h} V${y + r} Q${x},${y} ${x + rx},${y} H${x + w - rx} Q${x + w},${y} ${x + w},${y + r} V${y + h} Z`
}
