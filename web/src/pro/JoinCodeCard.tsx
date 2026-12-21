import { publicUrl } from '../lib/native'
import { Check, Copy, MessageCircle } from 'lucide-react'
import { useState } from 'react'
import { Ltr } from '../components/Numbers'
import { useI18n } from '../i18n/context'

function shareText(template: string, name: string, code: string): string {
  const link = publicUrl(`/pro/join?code=${encodeURIComponent(code)}`)
  return `${template.replace('{name}', name).replace('{code}', code)}\n${link}`
}

/** Join code in large type, with copy and WhatsApp share. */
export function JoinCodeCard({ code, pharmacyName, large = false }: { code: string; pharmacyName: string; large?: boolean }) {
  const { t } = useI18n()
  const [copied, setCopied] = useState(false)

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(code)
      setCopied(true)
      window.setTimeout(() => setCopied(false), 2000)
    } catch {
      // Clipboard blocked (insecure context): the code stays visible and selectable.
    }
  }

  const whatsapp = `https://wa.me/?text=${encodeURIComponent(shareText(t.pro.shareText, pharmacyName, code))}`

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <h2 className="text-sm font-semibold text-slate">{t.pro.joinCode}</h2>
      <p className={`font-semibold tracking-widest text-navy select-all ${large ? 'text-5xl' : 'text-3xl'}`}>
        <Ltr>{code}</Ltr>
      </p>
      <div className="flex flex-wrap gap-2">
        <button
          type="button"
          onClick={copy}
          className="inline-flex h-11 items-center gap-2 rounded-control border border-edge px-4 font-medium hover:border-teal hover:bg-teal-soft"
        >
          {copied ? <Check size={18} aria-hidden="true" className="text-teal-dark" /> : <Copy size={18} aria-hidden="true" />}
          <span aria-live="polite">{copied ? t.pro.copied : t.pro.copy}</span>
        </button>
        <a
          href={whatsapp}
          target="_blank"
          rel="noopener noreferrer"
          className="inline-flex h-11 items-center gap-2 rounded-control border border-edge px-4 font-medium hover:border-teal hover:bg-teal-soft"
        >
          <MessageCircle size={18} aria-hidden="true" />
          {t.pro.shareWhatsapp}
        </a>
      </div>
    </section>
  )
}
