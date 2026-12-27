import { ChevronLeft, ChevronRight, CircleCheck, KeyRound, LoaderCircle, MapPin, ScanFace } from 'lucide-react'
import { useEffect, useState } from 'react'
import { DateText, Distance, TimeOfDay } from '../components/Numbers'
import { Plural } from '../components/Template'
import { useI18n } from '../i18n/context'
import { getShifts, subscribePharmacyAttendance, type Shift } from '../data'
import { FormerBadge } from './FormerBadge'
import { useFormerMembers } from './formerMembers'


/** Today in Nouakchott (UTC+0, no daylight saving), as "YYYY-MM-DD". */
function today(): string {
  return new Date().toISOString().slice(0, 10)
}

function shiftDay(day: string, delta: number): string {
  const d = new Date(`${day}T00:00:00Z`)
  d.setUTCDate(d.getUTCDate() + delta)
  return d.toISOString().slice(0, 10)
}

/** Shifts that touch the day: started before its end and not finished before its start (overnight gardes included). */
async function fetchShifts(pharmacyId: string, day: string): Promise<Shift[]> {
  const start = `${day}T00:00:00Z`
  const end = `${shiftDay(day, 1)}T00:00:00Z`
  return getShifts(pharmacyId, start, end).catch(() => []) // logged by the data layer
}

/** Owner: who came, when they left (or are still there), day by day, updated live. */
export function AttendancePanel({ pharmacyId }: { pharmacyId: string }) {
  const { t, dir } = useI18n()
  const [day, setDay] = useState(today)
  const [result, setResult] = useState<{ day: string; shifts: Shift[] } | null>(null)
  const former = useFormerMembers(pharmacyId)

  useEffect(() => {
    let active = true
    const apply = (shifts: Shift[]) => {
      if (active) setResult({ day, shifts })
    }
    fetchShifts(pharmacyId, day).then(apply)
    // Clock-ins and clock-outs appear live (007; RLS lets only the owner receive them all).
    const unsubscribe = subscribePharmacyAttendance(pharmacyId, () => void fetchShifts(pharmacyId, day).then(apply))
    return () => {
      active = false
      unsubscribe()
    }
  }, [pharmacyId, day])

  const shifts = result?.day === day ? result.shifts : null
  const present = shifts?.filter((s) => s.check_out_at === null).length ?? 0
  const isToday = day === today()
  // Arrows follow the reading direction: "previous day" points to the start side.
  const Prev = dir === 'rtl' ? ChevronRight : ChevronLeft
  const Next = dir === 'rtl' ? ChevronLeft : ChevronRight
  const navButton =
    'flex size-10 shrink-0 items-center justify-center rounded-control border border-edge bg-white hover:border-teal hover:bg-teal-soft disabled:cursor-not-allowed disabled:opacity-50'

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2">
          <button type="button" className={navButton} aria-label={t.attendance.previousDay} onClick={() => setDay((d) => shiftDay(d, -1))}>
            <Prev size={18} aria-hidden="true" />
          </button>
          <h2 className="min-w-36 text-center font-semibold">
            {isToday ? t.attendance.today : <DateText day={day} />}
          </h2>
          <button
            type="button"
            className={navButton}
            aria-label={t.attendance.nextDay}
            disabled={isToday}
            onClick={() => setDay((d) => shiftDay(d, 1))}
          >
            <Next size={18} aria-hidden="true" />
          </button>
        </div>
        <label className="flex items-center gap-2 text-sm">
          <span className="text-slate">{t.attendance.pickDay}</span>
          <input
            type="date"
            dir="ltr"
            max={today()}
            value={day}
            onChange={(e) => e.target.value && setDay(e.target.value)}
            className="h-10 rounded-control border border-edge bg-white px-2 focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy"
          />
        </label>
      </div>

      {isToday && shifts && (
        <p className="text-sm">
          {present > 0 ? (
            <span className="inline-flex items-center gap-1 font-medium text-teal-dark">
              <CircleCheck size={16} aria-hidden="true" />
              <span className="text-navy">
                <Plural n={present} forms={t.attendance.presentNow} />
              </span>
            </span>
          ) : (
            <span className="text-slate">{t.attendance.nobodyNow}</span>
          )}
        </p>
      )}

      {shifts === null ? (
        <p className="inline-flex items-center gap-2 text-sm text-slate">
          <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : shifts.length === 0 ? (
        <p className="text-sm text-slate">{isToday ? t.attendance.emptyToday : t.attendance.emptyDay}</p>
      ) : (
        <ul className="flex flex-col divide-y divide-edge">
          {shifts.map((s) => {
            const gone = former.get(s.user_id)
            const name = s.profile?.full_name || s.profile?.email || gone?.name || t.attendance.formerMember
            const MethodIcon = { gps: MapPin, face: ScanFace, pin: KeyRound }[s.method]
            return (
              <li key={s.id} className="flex flex-col gap-1 py-3">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="inline-flex flex-wrap items-center gap-2">
                    <bdi className="font-medium">{name}</bdi>
                    {(gone || !s.profile) && <FormerBadge />}
                  </span>
                  <span className="inline-flex items-center gap-1 text-xs text-slate">
                    <MethodIcon size={14} aria-hidden="true" className="text-navy" />
                    {{ gps: t.attendance.methodGps, face: t.attendance.methodFace, pin: t.attendance.methodPin }[s.method]}
                    {s.distance_m !== null && (
                      <>
                        {' · '}
                        <Distance meters={s.distance_m} />
                      </>
                    )}
                  </span>
                </div>
                <dl className="flex flex-wrap gap-x-6 gap-y-1 text-sm">
                  <div className="flex gap-2">
                    <dt className="text-slate">{t.attendance.arrival}</dt>
                    <dd>
                      <TimeOfDay iso={s.check_in_at} />
                      {s.check_in_at.slice(0, 10) !== day && (
                        <span className="text-slate">
                          {' '}
                          (<DateText day={s.check_in_at.slice(0, 10)} />)
                        </span>
                      )}
                    </dd>
                  </div>
                  <div className="flex gap-2">
                    <dt className="text-slate">{t.attendance.departure}</dt>
                    <dd>
                      {s.check_out_at ? (
                        <>
                          <TimeOfDay iso={s.check_out_at} />
                          {s.check_out_at.slice(0, 10) !== day && (
                            <span className="text-slate">
                              {' '}
                              (<DateText day={s.check_out_at.slice(0, 10)} />)
                            </span>
                          )}
                        </>
                      ) : (
                        <span className="inline-flex items-center gap-1 font-medium text-teal-dark">
                          <CircleCheck size={14} aria-hidden="true" />
                          {t.attendance.stillThere}
                        </span>
                      )}
                    </dd>
                  </div>
                </dl>
              </li>
            )
          })}
        </ul>
      )}
    </section>
  )
}
