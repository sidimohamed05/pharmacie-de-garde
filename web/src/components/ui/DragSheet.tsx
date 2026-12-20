import { useRef, useState, type ReactNode } from 'react'

export type Snap = 'peek' | 'half' | 'full'

const NEXT: Record<Snap, Snap> = { peek: 'half', half: 'full', full: 'peek' }

/**
 * Sheet that stays over a map and slides between three heights: drag its top part (handle and
 * header), or tap the handle. The content scrolls inside. Not modal: the map stays usable.
 * Colors come from the --map-* variables (index.css).
 */
export function DragSheet({
  snap,
  onSnap,
  heights,
  header,
  label,
  handleLabel,
  children,
}: {
  snap: Snap
  onSnap: (snap: Snap) => void
  heights: Record<Snap, number>
  header: ReactNode
  label: string
  handleLabel: string
  children: ReactNode
}) {
  const [dragHeight, setDragHeight] = useState<number | null>(null)
  /** True right after a drag: the click that ends it must not open a link or tap the handle. */
  const dragged = useRef(false)

  const nearest = (h: number): Snap =>
    (Object.keys(heights) as Snap[]).reduce((best, s) => (Math.abs(heights[s] - h) < Math.abs(heights[best] - h) ? s : best), 'peek')

  return (
    <section
      aria-label={label}
      className={`absolute inset-x-0 bottom-0 z-20 flex flex-col overflow-hidden rounded-t-[30px] bg-(--map-panel) text-(--map-ink) shadow-[0_-12px_30px_rgba(6,24,47,.2)] ${
        dragHeight === null ? 'motion-safe:transition-[height] motion-safe:duration-200' : ''
      }`}
      style={{ height: dragHeight ?? heights[snap] }}
    >
      <div
        className="shrink-0 cursor-grab touch-none px-4 pt-1 select-none"
        onPointerDown={(e) => {
          if (e.button !== 0) return
          const y0 = e.clientY
          const h0 = heights[snap]
          let height: number | null = null
          dragged.current = false
          // On the window: a quick flick leaves the header before its first move event.
          const move = (ev: PointerEvent) => {
            const dy = y0 - ev.clientY
            if (height === null && Math.abs(dy) <= 6) return
            dragged.current = true
            height = Math.min(heights.full, Math.max(heights.peek, h0 + dy))
            setDragHeight(height)
          }
          const end = (ev: PointerEvent) => {
            window.removeEventListener('pointermove', move)
            window.removeEventListener('pointerup', end)
            window.removeEventListener('pointercancel', end)
            if (height !== null && ev.type === 'pointerup') onSnap(nearest(height))
            setDragHeight(null)
          }
          window.addEventListener('pointermove', move)
          window.addEventListener('pointerup', end)
          window.addEventListener('pointercancel', end)
        }}
        onDragStart={(e) => e.preventDefault()}
        onClickCapture={(e) => {
          if (!dragged.current) return
          dragged.current = false
          e.preventDefault()
          e.stopPropagation()
        }}
      >
        <button
          type="button"
          aria-label={handleLabel}
          title={handleLabel}
          aria-expanded={snap !== 'peek'}
          className="mx-auto flex h-6 w-24 items-center justify-center rounded-full focus-visible:outline-2 focus-visible:outline-teal"
          onClick={() => onSnap(NEXT[snap])}
        >
          <span className="h-1.25 w-11 rounded-full bg-(--map-handle)" />
        </button>
        {header}
      </div>
      <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-4 pb-[calc(20px+env(safe-area-inset-bottom))]">{children}</div>
    </section>
  )
}
