import tailwindcss from '@tailwindcss/vite'
import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    // @vladmandic/human (bundles TensorFlow.js) is ~1.6 MB, lazy-loaded only on face pages.
    chunkSizeWarningLimit: 1700,
  },
})
