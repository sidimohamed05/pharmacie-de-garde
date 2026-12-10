/**
 * Dawaï mark: a soft pharmacy cross (accent) in a primary square.
 * Same drawing as public/favicon.svg and public/apple-touch-icon.png (scripts/make-icons.mjs).
 * The corner radius stays 8 px whatever the size.
 */
export function Logo({ size = 28, className }: { size?: number; className?: string }) {
  const radius = (8 * 32) / size
  return (
    <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden="true" focusable="false" className={className}>
      <rect width="32" height="32" rx={radius} fill="var(--color-primary)" />
      <path d="M16 8.5v15M8.5 16h15" stroke="var(--color-accent)" strokeWidth="5.5" strokeLinecap="round" fill="none" />
    </svg>
  )
}
