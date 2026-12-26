import { Trash2 } from 'lucide-react'
import { useState } from 'react'
import { deleteMyAccount } from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from '../pro/errors'
import { ConfirmWordSheet } from './ConfirmWordSheet'

/** « Delete my account » (required by the stores): confirmed twice, then the app starts again signed out. */
export function DeleteAccount({ citizen = false }: { citizen?: boolean }) {
  const { t } = useI18n()
  const td = t.deleteAccount
  const [open, setOpen] = useState(false)

  const confirm = async (): Promise<string | null> => {
    try {
      await deleteMyAccount()
    } catch (e) {
      return proErrorMessage(e, t)
    }
    window.location.assign('/')
    return null
  }

  return (
    <>
      <button
        type="button"
        onClick={() => setOpen(true)}
        className="flex min-h-14 items-center gap-3 rounded-control px-3 text-start font-semibold text-danger hover:bg-danger-soft focus-visible:outline-2 focus-visible:outline-teal"
      >
        <Trash2 size={20} aria-hidden="true" />
        {citizen ? td.buttonCitizen : td.button}
      </button>
      <ConfirmWordSheet open={open} onClose={() => setOpen(false)} title={citizen ? td.buttonCitizen : td.button} word={td.word} action={td.action} onConfirm={confirm}>
        <p>{citizen ? td.textCitizen : td.text}</p>
      </ConfirmWordSheet>
    </>
  )
}
