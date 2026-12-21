import { Ban, CircleCheck, Clock, type LucideIcon } from 'lucide-react'
import type { PaymentStatus } from '../data'

// A status is a word + an icon, never color alone.
export const PAYMENT_LOOK: Record<PaymentStatus, { icon: LucideIcon; className: string }> = {
  pending: { icon: Clock, className: 'bg-warn-soft text-warn-ink' },
  confirmed: { icon: CircleCheck, className: 'bg-teal-soft text-teal-dark' },
  rejected: { icon: Ban, className: 'bg-mist text-danger' },
}
