# Dawaï — Android app (Capacitor)

The Android app is the same web app (`web/dist`) packed by **Capacitor 9** in `web/android`.
No Android Studio and no Android SDK on the laptop: **GitHub Actions** builds the APK
(`.github/workflows/android.yml`) on every push to `v2` that touches `web/`, or by hand
(Actions → *Android APK* → *Run workflow*).

- appId `mr.dawai.app`, name « دوائي », minSdk 26 (Android 8), target/compile SDK 37, Java 21, Node ≥ 24.
- Icons and splash: same as the PWA icon (white background, logo ≈ 52 % of the height), drawn from
  `design/logo-mark.svg` at the exact size of each density by `web/scripts/android-icons.mjs`
  (adaptive foreground + monochrome for Android 13+, Android 12+ splash icon 288 dp on white, older
  splash images). Previews: `design/android-preview/`. Never `@capacitor/assets` again (it shrinks the logo).
- Plugins: app (back button), status-bar, splash-screen, geolocation. Code: `web/src/lib/native.ts`,
  `native-app.ts`, `location.ts`. In the app: no service worker, no install card; email and shared
  links point to the site (`VITE_PUBLIC_SITE_URL`, default https://dawai-mr.vercel.app).
- Camera (barcode, face) works through the web view: Capacitor asks the Android permission.

## Download

Always the last build: https://github.com/sidimohamed05/pharmacie-de-garde/releases/download/android-latest/dawai-debug.apk
(also an artifact of each run, 14 days).

## Secrets (GitHub → Settings → Secrets and variables → Actions)

| Name | Value |
|---|---|
| `VITE_SUPABASE_URL` | same as `web/.env.local` |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | the publishable key `sb_publishable_…` (never `service_role` / `sb_secret_`: the build refuses anything else) |
| `VITE_MAPTILER_KEY` | optional; add `https://localhost` to its allowed origins at MapTiler, otherwise leave it out (OpenStreetMap) |
| `ANDROID_DEBUG_KEYSTORE_BASE64` | optional but recommended: `base64 -w0 debug.keystore` of a fixed debug key (alias `androiddebugkey`, password `android`), so each APK installs over the previous one |

## After a change of plugins or of `capacitor.config.ts`

Run `npx cap sync android` in `web/` and commit `web/android` (the copied web files are ignored by git).

## Google Play, later

1. Upload key: `keytool -genkeypair -v -keystore dawai-upload.jks -alias dawai -keyalg RSA -keysize 2048 -validity 10000`
   — keep the file and the passwords outside git (password manager + a copy offline). Losing it = asking Google to reset it.
2. Secrets `ANDROID_UPLOAD_KEYSTORE_BASE64`, `ANDROID_UPLOAD_KEYSTORE_PASSWORD`, `ANDROID_UPLOAD_KEY_ALIAS`, `ANDROID_UPLOAD_KEY_PASSWORD`;
   a `release` signingConfig read from environment variables; `./gradlew bundleRelease` → `.aab`.
3. Play Console (one-time fee), Play App Signing on, privacy policy URL (camera, position, face data),
   Data safety form, content rating, target SDK as required by Google that year.
4. `versionCode` must grow with every upload (the workflow uses the run number).
