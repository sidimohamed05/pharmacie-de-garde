import { useState } from 'react'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { useI18n } from '../../i18n/context'
import { DirectoryPicker } from './DirectoryPicker'
import { SupplierForm } from './SupplierForm'

/** A new supplier: from the shared directory, or the pharmacy's own when it is not there. */
export function AddSupplier({
  pharmacyId,
  canSetOpening,
  onFromDirectory,
  onCreated,
}: {
  pharmacyId: string
  canSetOpening: boolean
  onFromDirectory: (supplierId: string) => void | Promise<void>
  onCreated: (supplierId: string) => void | Promise<void>
}) {
  const { t } = useI18n()
  const td = t.directory
  const [own, setOwn] = useState(false)
  return (
    <div className="flex flex-col gap-3">
      <ChipRow label={t.purchases.newSupplier}>
        <Chip selected={!own} onClick={() => setOwn(false)}>
          {td.fromDirectory}
        </Chip>
        <Chip selected={own} onClick={() => setOwn(true)}>
          {td.own}
        </Chip>
      </ChipRow>
      {own ? (
        <SupplierForm pharmacyId={pharmacyId} supplier={null} canSetOpening={canSetOpening} onSaved={(id) => void onCreated(id)} />
      ) : (
        <DirectoryPicker pharmacyId={pharmacyId} onAdded={onFromDirectory} />
      )}
    </div>
  )
}
