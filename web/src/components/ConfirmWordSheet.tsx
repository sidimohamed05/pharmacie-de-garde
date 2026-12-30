import { Trash2 } from 'lucide-react'
import { useState, type FormEvent, type ReactNode } from 'react'
import { useI18n } from '../i18n/context'
import { Alert, Button, Form, TextField } from './Form'
import { BottomSheet } from './ui/BottomSheet'

/**
 * A deletion confirmed twice: first what will happen, then the user types a word. `onConfirm` returns an error message,
 * or null when done (the sheet then closes).
 */
export function ConfirmWordSheet({
  open,
  onClose,
  title,
  children,
  word,
  action,
  onConfirm,
  exact = false,
}: {
  open: boolean
  onClose: () => void
  title: string
  /** What will happen. */
  children: ReactNode
  word: string
  action: string
  onConfirm: () => Promise<string | null>
  /** The text must be typed letter for letter (capitals and spaces count). */
  exact?: boolean
}) {
  return (
    <BottomSheet open={open} onClose={onClose} title={title}>
      {open && (
        <Steps word={word} exact={exact} action={action} onConfirm={onConfirm} onClose={onClose}>
          {children}
        </Steps>
      )}
    </BottomSheet>
  )
}

function Steps({ children, word, exact, action, onConfirm, onClose }: { children: ReactNode; word: string; exact: boolean; action: string; onConfirm: () => Promise<string | null>; onClose: () => void }) {
  const { t } = useI18n()
  const tc = t.confirmWord
  const [second, setSecond] = useState(false)
  const [typed, setTyped] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const ok = exact ? typed === word : typed.trim().toLocaleUpperCase() === word.toLocaleUpperCase()

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!ok) return
    setBusy(true)
    setError(null)
    const failed = await onConfirm()
    setBusy(false)
    if (failed === null) onClose()
    else setError(failed)
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-3">
      {children}
      {second && <TextField label={tc.type.replace('{word}', word)} autoFocus autoComplete="off" value={typed} onChange={(e) => setTyped(e.target.value)} />}
      {error && <Alert kind="error">{error}</Alert>}
      <div className="flex flex-wrap gap-2">
        {second ? (
          <Button type="submit" loading={busy} loadingLabel={tc.working} disabled={!ok}>
            <Trash2 size={18} aria-hidden="true" />
            {action}
          </Button>
        ) : (
          <Button type="button" onClick={() => setSecond(true)}>
            {tc.continue}
          </Button>
        )}
        <Button type="button" variant="secondary" disabled={busy} onClick={onClose}>
          {tc.cancel}
        </Button>
      </div>
    </Form>
  )
}
