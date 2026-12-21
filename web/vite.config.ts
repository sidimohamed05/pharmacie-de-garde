import { createHash } from 'node:crypto'
import { readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import tailwindcss from '@tailwindcss/vite'
import react from '@vitejs/plugin-react'
import { defineConfig, type Plugin } from 'vite'

/** Larger built scripts (face recognition, barcode, file import) are kept only once used. */
const PRECACHE_MAX_BYTES = 300 * 1024
/** Fonts of the languages of the app (Arabic, Latin); other alphabets are never needed. */
const FONT = /^(cairo-(arabic|latin)|ibm-plex-sans-arabic-(arabic|latin)|ibm-plex-sans-latin)-\d{3}-normal-[\w-]+\.woff2$/

/**
 * Writes into dist/sw.js the list of the app's own files to keep for use without a connection and a
 * version made from it (public/sw.js). Files only: never data.
 */
function dawaiServiceWorker(): Plugin {
  let outDir = 'dist'
  let entry = ''
  return {
    name: 'dawai-sw',
    apply: 'build',
    configResolved(config) {
      outDir = config.build.outDir
    },
    generateBundle(_options, bundle) {
      for (const file of Object.values(bundle)) if (file.type === 'chunk' && file.isEntry) entry = file.fileName
    },
    closeBundle() {
      const assets = readdirSync(join(outDir, 'assets'))
      const files = [
        '/index.html',
        '/offline.html',
        '/favicon.svg',
        '/apple-touch-icon.png',
        '/manifest.webmanifest',
        ...readdirSync(join(outDir, 'icons')).map((f) => `/icons/${f}`),
        ...readdirSync(join(outDir, 'offline')).map((f) => `/offline/${f}`),
        ...assets
          .filter((f) => {
            if (FONT.test(f)) return true
            if (!/\.(js|css)$/.test(f)) return false
            return `assets/${f}` === entry || f.endsWith('.css') || statSync(join(outDir, 'assets', f)).size <= PRECACHE_MAX_BYTES
          })
          .map((f) => `/assets/${f}`),
      ]
      const version = createHash('sha256')
        .update(files.join('\n'))
        .update(readFileSync(join(outDir, 'index.html')))
        .digest('hex')
        .slice(0, 12)
      const swPath = join(outDir, 'sw.js')
      const sw = readFileSync(swPath, 'utf8')
      const next = sw
        .replace('__DAWAI_VERSION__', version)
        .replace(/\/\* __DAWAI_PRECACHE__ \*\/ \[[^\]]*\]/, JSON.stringify(files))
      if (next === sw || next.includes('__DAWAI_')) throw new Error('dawai-sw: placeholders not found in sw.js')
      writeFileSync(swPath, next)
      const bytes = files.reduce((sum, f) => sum + statSync(join(outDir, f)).size, 0)
      console.log(`dawai-sw: ${files.length} files kept for offline use (${Math.round(bytes / 1024)} KB), version ${version}`)
    },
  }
}

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), tailwindcss(), dawaiServiceWorker()],
  build: {
    // @vladmandic/human (bundles TensorFlow.js) is ~1.6 MB, lazy-loaded only on face pages.
    chunkSizeWarningLimit: 1700,
  },
})
