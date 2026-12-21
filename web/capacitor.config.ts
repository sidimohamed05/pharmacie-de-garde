import type { CapacitorConfig } from '@capacitor/cli'

// Android app (Capacitor). The web build (dist/) is packed into the APK; the site on Vercel is unchanged.
// Built by .github/workflows/android.yml. Nothing secret here.
const config: CapacitorConfig = {
  appId: 'mr.dawai.app',
  appName: 'دوائي',
  webDir: 'dist',
  android: {
    // https://localhost inside the app (default): secure context for the camera and the position.
    allowMixedContent: false,
  },
  plugins: {
    SplashScreen: {
      launchShowDuration: 3000, // at most; hidden as soon as the app has drawn (main.tsx)
      launchAutoHide: true,
      backgroundColor: '#FFFFFF',
      showSpinner: false,
      androidScaleType: 'CENTER_INSIDE',
    },
    // Android 15+: the app is drawn edge to edge; light icons on the navy bars.
    SystemBars: {
      insetsHandling: 'native',
      style: 'DARK',
    },
    StatusBar: {
      backgroundColor: '#0B2E59',
      style: 'DARK',
      overlaysWebView: false,
    },
  },
}

export default config
