import { Download, EllipsisVertical, Share, SquarePlus } from 'lucide-react'
import { useState } from 'react'
import logo from '../assets/logo-mark.svg'
import { BottomSheet } from '../components/ui/BottomSheet'
import { Button } from '../components/ui/Button'
import { useI18n } from '../i18n/context'
import { useInstallOffer } from '../lib/install'

function Step({ icon, children }: { icon: React.ReactNode; children: React.ReactNode }) {
  return (
    <li className="flex items-center gap-3">
      <span className="flex size-10 shrink-0 items-center justify-center rounded-xl bg-mist font-display font-extrabold text-navy">{icon}</span>
      <span className="text-[15px]">{children}</span>
    </li>
  )
}

/**
 * « ثبّت دوائي على هاتفك ». Shown only when the app is known NOT to be installed, and then it stays;
 * « Later » shrinks it to a small icon. Gone for good once installed.
 */
export function InstallCard({ className = '' }: { className?: string }) {
  const { t } = useI18n()
  const offer = useInstallOffer()
  const [steps, setSteps] = useState<'ios' | 'android' | null>(null)
  const kind = offer.kind

  const start = () => {
    if (kind === 'prompt') void offer.install()
    else if (kind === 'ios' || kind === 'android') setSteps(kind)
  }

  return (
    <>
      {kind &&
        (offer.collapsed ? (
          <div className={`flex ${className}`}>
            <button
              type="button"
              onClick={() => offer.setCollapsed(false)}
              className="inline-flex min-h-11 items-center gap-2 rounded-full bg-navy py-1.5 ps-1.5 pe-4 text-sm font-semibold text-white focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal"
            >
              <img src={logo} alt="" className="size-8 rounded-full" />
              <Download size={16} aria-hidden="true" className="text-lime" />
              {t.install.button}
            </button>
          </div>
        ) : (
          <section aria-labelledby="install-title" className={`flex flex-col gap-3 rounded-card bg-navy p-3.5 text-white ${className}`}>
            <div className="flex items-start gap-3">
              <img src={logo} alt="" className="size-11 shrink-0 rounded-xl" />
              <div className="min-w-0 flex-1">
                <h2 id="install-title" className="font-display text-[15px] font-extrabold">
                  {t.install.title}
                </h2>
                <p className="text-xs text-on-navy-muted">{t.install.text}</p>
              </div>
            </div>
            <div className="flex gap-2">
              <Button variant="primary" icon={Download} className="flex-1" onClick={start}>
                {t.install.button}
              </Button>
              <button
                type="button"
                onClick={() => offer.setCollapsed(true)}
                className="h-11 rounded-control px-4 text-sm font-semibold text-on-navy-muted hover:bg-white/10 hover:text-white focus-visible:outline-2 focus-visible:outline-lime"
              >
                {t.install.later}
              </button>
            </div>
          </section>
        ))}

      <BottomSheet open={steps !== null} onClose={() => setSteps(null)} title={steps === 'android' ? t.install.androidTitle : t.install.iosTitle}>
        {steps === 'android' ? (
          <ol className="flex flex-col gap-3">
            <Step icon={<EllipsisVertical size={20} aria-hidden="true" />}>{t.install.androidStep1}</Step>
            <Step icon={<Download size={20} aria-hidden="true" />}>{t.install.androidStep2}</Step>
            <Step icon="3">{t.install.androidStep3}</Step>
          </ol>
        ) : (
          <ol className="flex flex-col gap-3">
            <Step icon={<Share size={20} aria-hidden="true" />}>{t.install.iosStep1}</Step>
            <Step icon={<SquarePlus size={20} aria-hidden="true" />}>{t.install.iosStep2}</Step>
            <Step icon="3">{t.install.iosStep3}</Step>
          </ol>
        )}
        <Button size="lg" variant="dark" fullWidth className="mt-5" onClick={() => setSteps(null)}>
          {t.install.ok}
        </Button>
      </BottomSheet>
    </>
  )
}
