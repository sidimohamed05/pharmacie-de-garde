import { Link } from 'react-router'
import { Num } from '../components/Numbers'

export type SectionTab = {
  to: string
  label: string
  active: boolean
  /** Query string carried to the tab (e.g. the chosen period). */
  search?: string
  /** Counter beside the label; hidden at 0. */
  badge?: number
}

/** The tabs of a section that has one entry in the navigation. Switching tabs replaces the history entry. */
export function SectionTabs({ label, tabs }: { label: string; tabs: SectionTab[] }) {
  return (
    <nav aria-label={label} className="flex gap-1 rounded-card border border-edge bg-white p-1 print:hidden">
      {tabs.map((tab) => (
        <Link
          key={tab.to}
          to={`${tab.to}${tab.search ?? ''}`}
          replace
          aria-current={tab.active ? 'page' : undefined}
          className={`flex min-h-11 flex-1 items-center justify-center gap-1.5 rounded-control px-2 text-center text-sm font-bold focus-visible:outline-2 focus-visible:outline-teal ${
            tab.active ? 'bg-navy text-white' : 'hover:bg-mist'
          }`}
        >
          {tab.label}
          {!!tab.badge && (
            <span className={`min-w-6 rounded-full px-1.5 text-xs leading-6 font-extrabold ${tab.active ? 'bg-lime text-navy' : 'bg-navy text-lime'}`}>
              <Num value={tab.badge} />
            </span>
          )}
        </Link>
      ))}
    </nav>
  )
}
