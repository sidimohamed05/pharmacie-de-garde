import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { RouterProvider } from 'react-router/dom'
import { AuthProvider } from './auth/AuthProvider'
import './index.css'
import { I18nProvider } from './i18n/I18nProvider'
import { listenForInstall } from './lib/install'
import { setupNativeApp } from './lib/native-app'
import { registerServiceWorker } from './lib/service-worker'
import { router } from './router'

registerServiceWorker()
listenForInstall()

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <I18nProvider>
      <AuthProvider>
        <RouterProvider router={router} />
      </AuthProvider>
    </I18nProvider>
  </StrictMode>,
)

void setupNativeApp(router)
