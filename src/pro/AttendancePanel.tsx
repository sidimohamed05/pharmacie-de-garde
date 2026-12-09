import { ChevronLeft, ChevronRight, CircleCheck, KeyRound, LoaderCircle, ScanFace } from 'lucide-react'
import { useEffect, useState } from 'react'
import { DateText, Distance, TimeOfDay } from '../components/Numbers'
import { Plural } from '../components/Template'
import { useI18n } from '../i18n/context'
import { supabase } from '../lib/supabase'

type Shift = {
  id: string
  user_id: string
  check_in_at: string
  check_out_at: string | null
  method: 'face' | 'pin'
  distance_m: number | null
  profile: { full_name: string | null; email: string | null } | null
}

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
  const { data, error } = await supabase
    .from('attendance')
    .select('id, user_id, check_in_at, check_out_at, method, distance_m, profile:profiles(full_name, email)')
    .eq('pharmacy_id', pharmacyId)
    .lt('check_in_at', end)
    .or(`check_out_at.is.null,check_out_at.gte.${start}`)
    .order('check_in_at', { ascending: false })
  if (error) console.error('[attendance]', error)
  return (data as Shift[] | null) ?? []
}

/** Owner: who came, when they left (or are still there), day by day, updated live. */
export function AttendancePanel({ pharmacyId }: { pharmacyId: string }) {
  const { t, dir } = useI18n()
  const [day, setDay] = useState(today)
  const [result, setResult] = useState<{ day: string; shifts: Shift[] } | null>(null)

  useEffect(() => {
    let active = true
    const apply = (shifts: Shift[]) => {
      if (active) setResult({ day, shifts })
    }
    fetchShifts(pharmacyId, day).then(apply)
    // Clock-ins and clock-outs appear live (007; RLS lets only the owner receive them all).
    const channel = supabase
      .channel(`attendance-${pharmacyId}-${day}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'attendance', filter: `pharmacy_id=eq.${pharmacyId}` },
        () => void fetchShifts(pharmacyId, day).then(apply),
      )
      .subscribe()
    return () => {
      active = false
      void supabase.removeChannel(channel)
    }
  }, [pharmacyId, day])

  const shifts = result?.day === day ? result.shifts : null
  const present = shifts?.filter((s) => s.check_out_at === null).length ?? 0
  const isToday = day === today()
  // Arrows follow the reading direction: "previous day" points to the start side.
  const Prev = dir === 'rtl' ? ChevronRight : ChevronLeft
  const Next = dir === 'rtl' ? ChevronLeft : ChevronRight
  const navButton =
    'flex size-10 shrink-0 items-center justify-center rounded-md border border-line bg-surface hover:border-accent hover:bg-accent-soft disabled:cursor-not-allowed disabled:opacity-50'

  return (
    <section className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-4">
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
          <span className="text-fg-muted">{t.attendance.pickDay}</span>
          <input
            type="date"
            dir="ltr"
            max={today()}
            value={day}
            onChange={(e) => e.target.value && setDay(e.target.value)}
            className="h-10 rounded-md border border-line bg-surface px-2 focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-primary"
          />
        </label>
      </div>

      {isToday && shifts && (
        <p className="text-sm">
          {present > 0 ? (
            <span className="inline-flex items-center gap-1 font-medium text-open">
              <CircleCheck size={16} aria-hidden="true" />
              <span className="text-fg">
                <Plural n={present} forms={t.attendance.presentNow} />
              </span>
            </span>
          ) : (
            <span className="text-fg-muted">{t.attendance.nobodyNow}</span>
          )}
        </p>
      )}

      {shifts === null ? (
        <p className="inline-flex items-center gap-2 text-sm text-fg-muted">
          <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : shifts.length === 0 ? (
        <p className="text-sm text-fg-muted">{isToday ? t.attendance.emptyToday : t.attendance.emptyDay}</p>
      ) : (
        <ul className="flex flex-col divide-y divide-line">
          {shifts.map((s) => {
            const name = s.profile?.full_name || s.profile?.email || t.attendance.formerMember
            const MethodIcon = s.method === 'face' ? ScanFace : KeyRound
            return (
              <li key={s.id} className="flex flex-col gap-1 py-3">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <bdi className="font-medium">{name}</bdi>
                  <span className="inline-flex items-center gap-1 text-xs text-fg-muted">
                    <MethodIcon size={14} aria-hidden="true" className="text-primary" />
                    {s.method === 'face' ? t.attendance.methodFace : t.attendance.methodPin}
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
                    <dt className="text-fg-muted">{t.attendance.arrival}</dt>
                    <dd>
                      <TimeOfDay iso={s.check_in_at} />
                      {s.check_in_at.slice(0, 10) !== day && (
                        <span className="text-fg-muted">
                          {' '}
                          (<DateText day={s.check_in_at.slice(0, 10)} />)
                        </span>
                      )}
                    </dd>
                  </div>
                  <div className="flex gap-2">
                    <dt className="text-fg-muted">{t.attendance.departure}</dt>
                    <dd>
                      {s.check_out_at ? (
                        <>
                          <TimeOfDay iso={s.check_out_at} />
                          {s.check_out_at.slice(0, 10) !== day && (
                            <span className="text-fg-muted">
                              {' '}
                              (<DateText day={s.check_out_at.slice(0, 10)} />)
                            </span>
                          )}
                        </>
                      ) : (
                        <span className="inline-flex items-center gap-1 font-medium text-open">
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
