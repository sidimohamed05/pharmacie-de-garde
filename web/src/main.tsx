import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { RouterProvider } from 'react-router/dom'
import { AuthProvider } from './auth/AuthProvider'
import { startOfflineSync } from './data'
import './index.css'
import { I18nProvider } from './i18n/I18nProvider'
import { loadMessages, savedLang } from './i18n/messages'
import { listenForInstall } from './lib/install'
import { setupNativeApp } from './lib/native-app'
import { listenPushTaps, setupPushChannels } from './lib/push'
import { registerServiceWorker } from './lib/service-worker'
import { router } from './router'

registerServiceWorker()
listenForInstall()
// Public citizen data saved on the phone for use without a connection (IndexedDB, 028).
startOfflineSync()

// French and English are separate files: the chosen one is here before the first screen (Arabic if it cannot be).
void loadMessages(savedLang())
  .catch((error: unknown) => console.warn('[i18n]', error))
  .finally(() => {
    createRoot(document.getElementById('root')!).render(
      <StrictMode>
        <I18nProvider>
          <AuthProvider>
            <RouterProvider router={router} />
          </AuthProvider>
        </I18nProvider>
      </StrictMode>,
    )
  })

void setupNativeApp(router)
// A tap on a notification (Android app) opens its page.
void listenPushTaps((url) => void router.navigate(url))
// Notification channels (names, importance) exist from the first start, before any permission question.
void setupPushChannels().catch((error: unknown) => console.warn('[push]', error))
