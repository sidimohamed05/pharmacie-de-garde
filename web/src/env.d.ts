interface ImportMetaEnv {
  readonly VITE_SUPABASE_URL?: string
  readonly VITE_SUPABASE_PUBLISHABLE_KEY?: string
  /** Optional public MapTiler key (restricted to our domains). */
  readonly VITE_MAPTILER_KEY?: string
  /** Public site, for email and shared links from the Android app. Default: https://dawai-mr.vercel.app */
  readonly VITE_PUBLIC_SITE_URL?: string
  /** '1' shows unfinished features (prescription photo, assistant, availability alerts). Default: hidden. */
  readonly VITE_FEATURE_AI?: string
}

interface ImportMeta {
  readonly env: ImportMetaEnv
}
