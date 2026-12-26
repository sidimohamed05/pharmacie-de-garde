import { BadgeCheck, BookOpenCheck, ChevronLeft, ChevronRight, FilePen, LoaderCircle, Trash2, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { useSearchParams } from 'react-router'
import { ReleaseView } from '../../admin/ReleaseView'
import { UploadCard } from '../../admin/UploadCard'
import { ConfirmWordSheet } from '../../components/ConfirmWordSheet'
import { Alert, Button } from '../../components/Form'
import { MonthText, Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { clearRegistry, deleteRegistryDraft, getRegistryReleases, previewRegistryRelease, type RegistryRelease } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'

const isComplete = (r: RegistryRelease) => r.uploaded === r.total

/** Supervisor: yearly editions of the national registry (020). ?r=<id>: one edition. */
export default function RegistryPage() {
  const { t, dir } = useI18n()
  const tr = t.admin.registry
  const [params, setParams] = useSearchParams()
  const [releases, setReleases] = useState<RegistryRelease[] | null>(null)
  const [error, setError] = useState<string | null>(null)
  const openId = params.get('r')
  const [clearing, setClearing] = useState(false)
  const [notice, setNotice] = useState<{ converted: number; deleted: number } | null>(null)
  const [ready, setReady] = useState<string | null>(null)
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  const Back = dir === 'rtl' ? ChevronRight : ChevronLeft

  const load = useCallback(async () => {
    try {
      const list = await getRegistryReleases()
      setReleases(list)
      setError(null)
      return list
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [t])

  // Opening a draft compares it again: the catalog may have changed since.
  useEffect(() => {
    let active = true
    const run = async () => {
      let list = await getRegistryReleases()
      const open = list.find((r) => r.id === openId)
      if (open && !open.applied_at && isComplete(open)) {
        await previewRegistryRelease(open.id)
        list = await getRegistryReleases()
      }
      if (!active) return
      setReleases(list)
      setReady(openId)
      setError(null)
    }
    run().catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [openId, t])

  const open = ready === openId ? releases?.find((r) => r.id === openId && isComplete(r)) : undefined
  const close = () => setParams({})

  const clear = async (): Promise<string | null> => {
    try {
      setNotice(await clearRegistry())
    } catch (e) {
      return proErrorMessage(e, t)
    }
    await load()
    return null
  }

  const remove = async (id: string) => {
    try {
      await deleteRegistryDraft(id)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    await load()
  }

  return (
    <ProPage
      title={open ? <MonthText day={open.released_on} /> : tr.title}
      subtitle={open ? tr.title : tr.subtitle}
      icon={BookOpenCheck}
      back={open ? '/admin/registry' : '/pro/settings'}
      trail={[
        { label: t.proNav.settings, to: '/pro/settings' },
        ...(open ? [{ label: tr.title, to: '/admin/registry' }] : []),
      ]}
    >
      {error && <Alert kind="error">{error}</Alert>}
      {openId && !open ? (
        releases !== null && ready === openId ? (
          <div className="flex flex-col items-start gap-3">
            <Alert kind="error">{t.pro.errors.release_not_found}</Alert>
            <Button type="button" onClick={close}>
              {tr.allReleases}
            </Button>
          </div>
        ) : (
          !error && (
            <p role="status" className="inline-flex items-center gap-2 text-slate">
              <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
              {tr.comparing}
            </p>
          )
        )
      ) : open ? (
        <>
          <button type="button" onClick={close} className="hidden min-h-11 items-center gap-1 self-start font-semibold text-teal-dark hover:underline lg:inline-flex">
            <Back size={18} aria-hidden="true" />
            {tr.allReleases}
          </button>
          <ReleaseView
            key={open.id}
            release={open}
            onChange={async () => (await load())?.find((r) => r.id === open.id)}
            onDeleted={() => {
              setReleases((list) => list?.filter((r) => r.id !== open.id) ?? null)
              close()
            }}
          />
        </>
      ) : (
        <>
          {notice && (
            <Alert kind="success">
              <Template text={tr.cleared} values={{ converted: <Num value={notice.converted} />, deleted: <Num value={notice.deleted} /> }} />
            </Alert>
          )}
          <UploadCard onUploaded={(id) => setParams({ r: id })} />
          <section className="flex flex-col rounded-card border border-edge bg-white">
            <h2 className="p-4 text-lg">{tr.releases}</h2>
            {releases === null ? (
              !error && <p className="px-4 pb-4 text-slate">{t.common.loading}</p>
            ) : releases.length === 0 ? (
              <p className="px-4 pb-4 text-slate">{tr.noRelease}</p>
            ) : (
              <ul className="divide-y divide-edge border-t border-edge">
                {releases.map((r) => {
                  const complete = isComplete(r)
                  const Icon = r.applied_at ? BadgeCheck : complete ? FilePen : TriangleAlert
                  const text = (
                    <>
                      <Icon size={22} aria-hidden="true" className={r.applied_at ? 'shrink-0 text-teal-dark' : 'shrink-0 text-warn-ink'} />
                      <span className="min-w-0 flex-1">
                        <span className="block font-bold">
                          <MonthText day={r.released_on} />
                        </span>
                        <span className="block text-sm text-slate">
                          {r.applied_at ? tr.stateApplied : complete ? tr.stateDraft : tr.stateIncomplete}
                          {' · '}
                          <Template text={tr.lineCount} values={{ lines: <Num value={r.uploaded} /> }} />
                        </span>
                      </span>
                    </>
                  )
                  return (
                    <li key={r.id}>
                      {complete ? (
                        <button type="button" onClick={() => setParams({ r: r.id })} className="flex min-h-16 w-full items-center gap-3 px-4 py-3 text-start hover:bg-mist">
                          {text}
                          <Chevron size={18} aria-hidden="true" className="text-slate" />
                        </button>
                      ) : (
                        <div className="flex min-h-16 items-center gap-3 px-4 py-3">
                          {text}
                          <Button type="button" variant="secondary" onClick={() => void remove(r.id)}>
                            {tr.deleteDraft}
                          </Button>
                        </div>
                      )}
                    </li>
                  )
                })}
              </ul>
            )}
          </section>
          <section className="flex flex-col items-start gap-2 rounded-card border border-edge bg-white p-4">
            <h2 className="text-lg">{tr.clearTitle}</h2>
            <p className="text-sm text-slate">{tr.clearHint}</p>
            <Button type="button" variant="secondary" onClick={() => setClearing(true)}>
              <Trash2 size={18} aria-hidden="true" />
              {tr.clearTitle}
            </Button>
          </section>
          <ConfirmWordSheet open={clearing} onClose={() => setClearing(false)} title={tr.clearTitle} word={tr.word} action={tr.clearTitle} onConfirm={clear}>
            <p>{tr.clearText}</p>
          </ConfirmWordSheet>
        </>
      )}
    </ProPage>
  )
}
