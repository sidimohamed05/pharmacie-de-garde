import type { createBrowserRouter } from 'react-router'
import { isNativeApp } from './native'

type Router = ReturnType<typeof createBrowserRouter>

/**
 * Android app only (does nothing on the site): status bar, splash screen, back button.
 * Plugins are loaded on demand, so the site never downloads them.
 */
export async function setupNativeApp(router: Router): Promise<void> {
  if (!isNativeApp) return
  const [{ App }, { SplashScreen }, { StatusBar, Style }] = await Promise.all([
    import('@capacitor/app'),
    import('@capacitor/splash-screen'),
    import('@capacitor/status-bar'),
  ])

  // Navy bar, light icons. Android 15+ draws edge to edge: the colour comes from the theme
  // (android/app/src/main/res/values/styles.xml) and SystemBars (capacitor.config.ts).
  await StatusBar.setStyle({ style: Style.Dark }).catch(() => undefined)
  await StatusBar.setBackgroundColor({ color: '#0B2E59' }).catch(() => undefined)

  // Back button: closes an open sheet first, then the previous screen (react-router), then leaves the app
  // (also from /pro: the pharmacist's home screen, where the app reopens).
  await App.addListener('backButton', () => {
    const sheets = document.querySelectorAll<HTMLDialogElement>('dialog[open]')
    const top = sheets[sheets.length - 1]
    if (top) {
      top.close() // BottomSheet listens to "close"
      return
    }
    const idx = (window.history.state as { idx?: number } | null)?.idx ?? 0
    if (idx > 0) void router.navigate(-1)
    else if (!['/', '/pro'].includes(router.state.location.pathname)) void router.navigate('/', { replace: true })
    else void App.exitApp()
  })

  // dawai://open/login (from the website after a password reset) → that screen in the app.
  await App.addListener('appUrlOpen', ({ url }) => {
    const path = url.replace(/^dawai:\/\/open/, '')
    if (path.startsWith('/') && url.startsWith('dawai://')) void router.navigate(path, { replace: true })
  })

  // The page has drawn: hide the splash (it hides by itself after 3 s at most).
  requestAnimationFrame(() => void SplashScreen.hide().catch(() => undefined))
}

/** « 2.0.17 (17) » in the Android app (versionName, versionCode = CI build number); null on the site or without answer. */
export async function appVersion(): Promise<string | null> {
  if (!isNativeApp) return null
  const { App } = await import('@capacitor/app')
  let timer: ReturnType<typeof setTimeout> | undefined
  const late = new Promise<null>((resolve) => {
    timer = setTimeout(() => resolve(null), 8_000)
  })
  const info = await Promise.race([App.getInfo().catch(() => null), late]).finally(() => clearTimeout(timer))
  return info ? `${info.version} (${info.build})` : null
}
