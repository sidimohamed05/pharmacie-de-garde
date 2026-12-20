import { Download, Share, SquarePlus, X } from 'lucide-react'
import { useState } from 'react'
import logo from '../assets/logo-mark.svg'
import { BottomSheet } from '../components/ui/BottomSheet'
import { Button } from '../components/ui/Button'
import { IconButton } from '../components/ui/IconButton'
import { useI18n } from '../i18n/context'
import { useInstallOffer } from '../lib/install'

/**
 * « ثبّت دوائي على هاتفك ». Hidden when the app is installed, when the browser cannot install it,
 * and for 7 days after it is closed. On iPhone the button explains Share → Add to Home Screen.
 */
export function InstallCard({ className = '' }: { className?: string }) {
  const { t } = useI18n()
  const offer = useInstallOffer()
  const [iosOpen, setIosOpen] = useState(false)
  if (!offer.kind && !iosOpen) return null

  return (
    <>
      {offer.kind && (
        <section aria-labelledby="install-title" className={`flex flex-col gap-3 rounded-card bg-navy p-3.5 text-white ${className}`}>
          <div className="flex items-start gap-3">
            <img src={logo} alt="" className="size-11 shrink-0 rounded-xl" />
            <div className="min-w-0 flex-1">
              <h2 id="install-title" className="font-display text-[15px] font-extrabold">
                {t.install.title}
              </h2>
              <p className="text-xs text-on-navy-muted">{t.install.text}</p>
            </div>
            <IconButton variant="onDark" icon={X} label={t.install.close} onClick={offer.dismiss} />
          </div>
          <Button variant="primary" icon={Download} fullWidth onClick={() => (offer.kind === 'ios' ? setIosOpen(true) : void offer.install())}>
            {t.install.button}
          </Button>
        </section>
      )}

      <BottomSheet open={iosOpen} onClose={() => setIosOpen(false)} title={t.install.iosTitle}>
        <ol className="flex flex-col gap-3">
          <li className="flex items-center gap-3">
            <span className="flex size-10 shrink-0 items-center justify-center rounded-xl bg-mist text-navy">
              <Share size={20} aria-hidden="true" />
            </span>
            <span className="text-[15px]">{t.install.iosStep1}</span>
          </li>
          <li className="flex items-center gap-3">
            <span className="flex size-10 shrink-0 items-center justify-center rounded-xl bg-mist text-navy">
              <SquarePlus size={20} aria-hidden="true" />
            </span>
            <span className="text-[15px]">{t.install.iosStep2}</span>
          </li>
          <li className="flex items-center gap-3">
            <span className="flex size-10 shrink-0 items-center justify-center rounded-xl bg-lime font-display font-extrabold text-navy">3</span>
            <span className="text-[15px]">{t.install.iosStep3}</span>
          </li>
        </ol>
        <Button size="lg" variant="dark" fullWidth className="mt-5" onClick={() => setIosOpen(false)}>
          {t.install.ok}
        </Button>
      </BottomSheet>
    </>
  )
}
