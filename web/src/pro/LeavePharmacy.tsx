import { LogOut } from 'lucide-react'
import { useState } from 'react'
import { useNavigate } from 'react-router'
import { Alert, Button } from '../components/Form'
import { Template } from '../components/Template'
import { BottomSheet } from '../components/ui/BottomSheet'
import { leavePharmacy } from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from './errors'
import { useMembership, type Membership } from './membership'

/**
 * A worker leaves the pharmacy (033): asked once more in a sheet, then back to /pro, which offers
 * to join (with a code) or to create a pharmacy. The owner never sees this (ownership transfer comes later).
 */
export function LeavePharmacy({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const tl = t.pro.leavePharmacy
  const { refresh } = useMembership()
  const navigate = useNavigate()
  const [open, setOpen] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const pharmacy = <bdi>{membership.pharmacy.name}</bdi>

  const leave = async () => {
    setBusy(true)
    setError(null)
    try {
      await leavePharmacy(membership.pharmacy_id)
    } catch (e) {
      setBusy(false)
      setError(proErrorMessage(e, t))
      return
    }
    await refresh()
    setBusy(false)
    setOpen(false)
    navigate('/pro', { replace: true })
  }

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <h2 className="text-sm font-semibold text-slate">{tl.title}</h2>
      <p className="text-sm text-slate">
        <Template text={tl.text} values={{ pharmacy }} />
      </p>
      {error && !open && <Alert kind="error">{error}</Alert>}
      <div>
        <Button type="button" variant="secondary" onClick={() => setOpen(true)}>
          <LogOut size={18} aria-hidden="true" />
          {tl.button}
        </Button>
      </div>
      <BottomSheet open={open} onClose={() => !busy && setOpen(false)} title={tl.title}>
        <div className="flex flex-col gap-3">
          <p className="font-semibold">
            <Template text={tl.confirm} values={{ pharmacy }} />
          </p>
          <p className="text-sm text-slate">{tl.details}</p>
          {error && <Alert kind="error">{error}</Alert>}
          <div className="flex flex-wrap gap-2">
            <Button type="button" variant="danger" loading={busy} loadingLabel={tl.leaving} onClick={() => void leave()}>
              <LogOut size={18} aria-hidden="true" />
              {tl.yes}
            </Button>
            <Button type="button" variant="secondary" disabled={busy} onClick={() => setOpen(false)}>
              {tl.cancel}
            </Button>
          </div>
        </div>
      </BottomSheet>
    </section>
  )
}
