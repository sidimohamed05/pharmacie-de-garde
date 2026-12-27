import { useEffect, useId, useRef, type ReactNode } from 'react'
import { X } from 'lucide-react'
import { useI18n } from '../../i18n/context'
import { IconButton } from './IconButton'

/** The white sheet itself (rounded top, grab handle). Also usable as a persistent panel. */
export function SheetSurface({ children, className = '' }: { children: ReactNode; className?: string }) {
  return (
    <div className={`rounded-t-[30px] bg-white px-4.5 pt-3 pb-[calc(22px+env(safe-area-inset-bottom))] text-navy shadow-sheet ${className}`}>
      <div aria-hidden="true" className="mx-auto mb-3 h-1.25 w-11 rounded-full bg-edge" />
      {children}
    </div>
  )
}

type Props = {
  open: boolean
  onClose: () => void
  title: ReactNode
  children: ReactNode
  /** Room for a document on a large screen. */
  wide?: boolean
}

/**
 * Modal sheet from the bottom of the screen. Native <dialog>: focus is kept inside,
 * Esc closes it, the page behind is inert. A tap on the backdrop closes it too.
 */
export function BottomSheet({ open, onClose, title, children, wide = false }: Props) {
  const { t } = useI18n()
  const ref = useRef<HTMLDialogElement>(null)
  const titleId = useId()

  useEffect(() => {
    const dialog = ref.current
    if (!dialog) return
    if (open && !dialog.open) dialog.showModal()
    if (!open && dialog.open) dialog.close()
  }, [open])

  return (
    <dialog
      ref={ref}
      aria-labelledby={titleId}
      onClose={onClose}
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose()
      }}
      className={`m-0 mt-auto max-h-[85dvh] w-full max-w-none bg-transparent p-0 backdrop:bg-navy/45 sm:mx-auto ${wide ? 'sm:max-w-3xl' : 'sm:max-w-md'}`}
    >
      <SheetSurface className="max-h-[85dvh] overflow-y-auto">
        <div className="mb-3 flex items-center justify-between gap-3">
          <h2 id={titleId} className="font-display text-xl font-extrabold">
            {title}
          </h2>
          <IconButton icon={X} label={t.ui.close} variant="neutral" onClick={onClose} />
        </div>
        {children}
      </SheetSurface>
    </dialog>
  )
}
