import { LoaderCircle, MapPin, MapPinOff, Monitor, RotateCcw, Settings } from 'lucide-react'
import { useEffect, useRef } from 'react'
import { Button } from '../components/Form'
import { Distance } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { openLocationSettings } from '../lib/location'
import { isNativeApp } from '../lib/native'
import type { SaleLocationRule } from '../lib/saleLocation'
import type { useSaleLocation } from './useSaleLocation'

/** Where the seller stands for « sales inside the pharmacy only »: a word and an icon, and what to do. */
export function SaleLocationNotice({ rule, state }: { rule: SaleLocationRule | null | undefined; state: ReturnType<typeof useSaleLocation> }) {
  const { t } = useI18n()
  const ts = t.saleLocation
  // A refusal comes from a button at the bottom of the page: bring the reason into view.
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (state.problem) box.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' })
  }, [state.problem])
  if (!rule?.enabled) return null
  if (rule.device) {
    return (
      <p className="flex items-center gap-2 text-sm font-medium text-teal-dark">
        <Monitor size={16} aria-hidden="true" className="shrink-0" />
        <Template text={ts.approvedDevice} values={{ name: <bdi>{rule.device}</bdi> }} />
      </p>
    )
  }
  const { problem, reading, inside, retry } = state
  if (reading) {
    return (
      <p role="status" className="flex items-center gap-2 text-sm text-slate">
        <LoaderCircle size={16} aria-hidden="true" className="shrink-0 motion-safe:animate-spin" />
        {ts.reading}
      </p>
    )
  }
  if (!problem) {
    return inside ? (
      <p role="status" className="flex items-center gap-2 text-sm font-medium text-teal-dark">
        <MapPin size={16} aria-hidden="true" className="shrink-0" />
        {ts.inside}
      </p>
    ) : null
  }
  const permission = problem.kind === 'denied' || problem.kind === 'off'
  return (
    <div ref={box} role="alert" className="flex flex-col gap-3 rounded-card bg-warn-soft p-3">
      <p className="flex items-start gap-2 font-semibold">
        <MapPinOff size={20} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
        <span>
          {problem.kind === 'outside' ? (
            <Template text={ts.outside} values={{ distance: <Distance meters={problem.distance} /> }} />
          ) : permission ? (
            ts.enable
          ) : problem.kind === 'mock' ? (
            ts.mock
          ) : problem.kind === 'inaccurate' ? (
            ts.inaccurate
          ) : (
            ts.unavailable
          )}
        </span>
      </p>
      {permission && <p className="text-sm">{isNativeApp ? (problem.kind === 'off' ? ts.offHelp : ts.deniedHelp) : ts.browserHelp}</p>}
      <div className="flex flex-wrap gap-2">
        {permission && isNativeApp && (
          <Button type="button" onClick={() => void openLocationSettings(problem.kind === 'off' ? 'off' : 'denied')}>
            <Settings size={18} aria-hidden="true" />
            {ts.openSettings}
          </Button>
        )}
        <Button type="button" variant="secondary" onClick={retry}>
          <RotateCcw size={18} aria-hidden="true" />
          {ts.retry}
        </Button>
      </div>
    </div>
  )
}
