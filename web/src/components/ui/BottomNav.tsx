import type { LucideIcon } from 'lucide-react'
import { Link } from 'react-router'

export type BottomNavItem = { key: string; label: string; icon: LucideIcon; to: string }
export type BottomNavAction = { label: string; icon: LucideIcon; to?: string; onClick?: () => void }

type Props = {
  /** Two items on each side of the centre action (reading order follows the page direction). */
  items: [BottomNavItem, BottomNavItem, BottomNavItem, BottomNavItem]
  action: BottomNavAction
  /** Key of the current item. */
  current?: string
  /** fixed = to the viewport (app); absolute = to the nearest positioned parent (previews). */
  placement?: 'fixed' | 'absolute'
  label: string
}

function Item({ item, active }: { item: BottomNavItem; active: boolean }) {
  const Icon = item.icon
  return (
    <Link
      to={item.to}
      aria-current={active ? 'page' : undefined}
      className={`flex h-14 w-14 flex-col items-center justify-center gap-0.5 rounded-control text-[11px] focus-visible:outline-2 focus-visible:outline-lime ${active ? 'font-semibold text-lime' : 'font-medium text-on-navy-muted hover:text-white'}`}
    >
      <Icon size={22} strokeWidth={2} aria-hidden="true" />
      {item.label}
    </Link>
  )
}

/** Floating navy bottom bar with a raised teal button in the middle. */
export function BottomNav({ items, action, current, placement = 'fixed', label }: Props) {
  const ActionIcon = action.icon
  const actionInner = (
    <>
      <span className="flex size-16.5 items-center justify-center rounded-full border-5 border-mist bg-teal text-white shadow-fab">
        <ActionIcon size={28} strokeWidth={2} aria-hidden="true" />
      </span>
      <span className="text-[11px] font-bold text-white">{action.label}</span>
    </>
  )
  const actionClass =
    '-mt-11 flex flex-col items-center gap-1 rounded-full focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime'

  return (
    <nav
      aria-label={label}
      className={`${placement} inset-x-3 bottom-[calc(14px+env(safe-area-inset-bottom))] z-40 flex h-17.5 items-center justify-around rounded-[24px] bg-navy px-1.5`}
    >
      <Item item={items[0]} active={current === items[0].key} />
      <Item item={items[1]} active={current === items[1].key} />
      {action.to ? (
        <Link to={action.to} className={actionClass}>
          {actionInner}
        </Link>
      ) : (
        <button type="button" onClick={action.onClick} className={actionClass}>
          {actionInner}
        </button>
      )}
      <Item item={items[2]} active={current === items[2].key} />
      <Item item={items[3]} active={current === items[3].key} />
    </nav>
  )
}
