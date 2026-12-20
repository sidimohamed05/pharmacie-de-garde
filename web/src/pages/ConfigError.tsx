import { useI18n } from '../i18n/context'
import { MessageScreen } from './MessageScreen'

export function ConfigError({ message }: { message: string }) {
  const { t } = useI18n()
  return (
    <MessageScreen title={t.config.title} text={t.config.help}>
      <pre dir="ltr" className="overflow-x-auto rounded-card bg-white p-4 text-start text-xs whitespace-pre-wrap text-navy">
        {message}
      </pre>
    </MessageScreen>
  )
}
