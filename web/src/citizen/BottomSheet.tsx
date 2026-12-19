import { useRef, useState, type ReactNode } from 'react'

export type Snap = 'peek' | 'half' | 'full'

const NEXT: Record<Snap, Snap> = { peek: 'half', half: 'full', full: 'peek' }

/**
 * Mobile results list that slides over the map: drag the handle (or tap it) between
 * three heights. The content scrolls inside; only the handle area drags.
 */
export function BottomSheet({
  snap,
  onSnap,
  heights,
  header,
  label,
  expandLabel,
  children,
}: {
  snap: Snap
  onSnap: (snap: Snap) => void
  heights: Record<Snap, number>
  header: ReactNode
  label: string
  expandLabel: string
  children: ReactNode
}) {
  const [dragHeight, setDragHeight] = useState<number | null>(null)
  const start = useRef<{ y: number; h: number; moved: boolean } | null>(null)
  const height = dragHeight ?? heights[snap]

  const nearest = (h: number): Snap =>
    (Object.keys(heights) as Snap[]).reduce((best, s) => (Math.abs(heights[s] - h) < Math.abs(heights[best] - h) ? s : best), 'peek')

  return (
    <section
      aria-label={label}
      className={`absolute inset-x-0 bottom-0 z-[1000] flex flex-col rounded-t-lg border-t border-line bg-surface ${
        dragHeight === null ? 'transition-[height] duration-200 ease-out' : ''
      }`}
      style={{ height }}
    >
      <div
        className="shrink-0 cursor-grab touch-none select-none px-4 pt-2 pb-2"
        onPointerDown={(e) => {
          start.current = { y: e.clientY, h: heights[snap], moved: false }
          e.currentTarget.setPointerCapture(e.pointerId)
        }}
        onPointerMove={(e) => {
          const s = start.current
          if (!s) return
          const dy = s.y - e.clientY
          if (Math.abs(dy) > 4) s.moved = true
          if (s.moved) setDragHeight(Math.min(heights.full, Math.max(heights.peek, s.h + dy)))
        }}
        onPointerUp={() => {
          const s = start.current
          start.current = null
          if (s?.moved && dragHeight !== null) onSnap(nearest(dragHeight))
          else if (s) onSnap(NEXT[snap]) // a tap cycles peek → half → full
          setDragHeight(null)
        }}
        onPointerCancel={() => {
          start.current = null
          setDragHeight(null)
        }}
      >
        <button
          type="button"
          aria-label={expandLabel}
          aria-expanded={snap !== 'peek'}
          className="mx-auto mb-2 flex h-5 w-16 items-center justify-center"
          onClick={(e) => {
            // Pointer taps are handled on pointerup above; this is for the keyboard (detail 0).
            if (e.detail === 0) onSnap(NEXT[snap])
          }}
        >
          <span className="h-1 w-10 rounded-full bg-line" />
        </button>
        {header}
      </div>
      <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-4 pb-4">{children}</div>
    </section>
  )
}
