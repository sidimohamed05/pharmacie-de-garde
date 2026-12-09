import { CircleCheck, Clock, LogIn, LogOut, ScanFace, TriangleAlert } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { useAuth } from '../auth/context'
import { TimeOfDay } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import type { Membership } from './membership'
import { fetchFaceStatus, fetchOpenShift, type FaceStatus, type OpenShift } from './presence'

const bigButton =
  'flex h-14 w-full items-center justify-center gap-2 rounded-md text-lg font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary'
const linkClass = 'text-sm text-primary underline underline-offset-2'

/** Member's attendance: one big button, "clock in" or "clock out" depending on the current shift. */
export function AttendanceCard({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const { user } = useAuth()
  const [shift, setShift] = useState<OpenShift | undefined>(undefined)
  const [face, setFace] = useState<FaceStatus | null | undefined>(undefined)

  useEffect(() => {
    if (!user) return
    let active = true
    Promise.all([fetchOpenShift(membership.pharmacy_id, user.id), fetchFaceStatus()]).then(([s, f]) => {
      if (!active) return
      setShift(s)
      setFace(f)
    })
    return () => {
      active = false
    }
  }, [membership.pharmacy_id, user])

  const loading = shift === undefined || face === undefined

  return (
    <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
      <h2 className="inline-flex items-center gap-2 font-semibold">
        <Clock size={18} aria-hidden="true" className="text-primary" />
        {t.presence.cardTitle}
      </h2>

      {loading ? (
        <p className="text-sm text-fg-muted">{t.common.loading}</p>
      ) : !face?.enrolled ? (
        <>
          <p className="text-sm">{t.presence.enrollFirst}</p>
          <Link to="/pro/face" className={`${bigButton} bg-primary text-white hover:bg-primary/90`}>
            <ScanFace size={22} aria-hidden="true" />
            {t.presence.enrollNow}
          </Link>
        </>
      ) : (
        <>
          {shift ? (
            <p className="inline-flex items-center gap-2 text-sm font-medium text-open">
              <CircleCheck size={16} aria-hidden="true" />
              <span className="text-fg">
                <Template text={t.presence.checkedInSince} values={{ time: <TimeOfDay iso={shift.check_in_at} /> }} />
              </span>
            </p>
          ) : (
            <p className="text-sm text-fg-muted">{t.presence.notCheckedIn}</p>
          )}
          <Link
            to="/pro/clock"
            className={
              shift
                ? `${bigButton} border border-line bg-surface text-fg hover:border-accent hover:bg-accent-soft`
                : `${bigButton} bg-primary text-white hover:bg-primary/90`
            }
          >
            {shift ? <LogOut size={22} aria-hidden="true" /> : <LogIn size={22} aria-hidden="true" />}
            {shift ? t.presence.checkOut : t.presence.checkIn}
          </Link>
          <Link to="/pro/face" className={`self-start ${linkClass}`}>
            {t.presence.manageFace}
          </Link>
        </>
      )}

      {membership.pharmacy.demo_mode && (
        <p className="inline-flex items-start gap-2 text-sm text-warning">
          <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
          <span className="text-fg">{t.presence.demoActive}</span>
        </p>
      )}
    </section>
  )
}
