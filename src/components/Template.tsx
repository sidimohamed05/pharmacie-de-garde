import { Fragment, type ReactNode } from 'react'
import { useI18n } from '../i18n/context'
import { Num } from './Numbers'

/** Renders a translated string with {placeholders} replaced by React nodes. */
export function Template({ text, values }: { text: string; values: Record<string, ReactNode> }) {
  const parts = text.split(/(\{\w+\})/)
  return (
    <>
      {parts.map((part, i) => {
        const key = part.match(/^\{(\w+)\}$/)?.[1]
        return <Fragment key={i}>{key && key in values ? values[key] : part}</Fragment>
      })}
    </>
  )
}

export type PluralForms = Record<'one' | 'two' | 'few' | 'many' | 'other', string>

/** Correct plural form for the language (Arabic has 6 categories); {n} goes through <Num>. */
export function Plural({ n, forms }: { n: number; forms: PluralForms }) {
  const { lang } = useI18n()
  // Plural rules follow the language itself (Arabic grammar), not the number-format locale.
  const category = new Intl.PluralRules(lang).select(n)
  const text = forms[category as keyof PluralForms] ?? forms.other
  return <Template text={text} values={{ n: <Num value={n} /> }} />
}
