// Copies only the Human models Dawaï needs into public/models (no CDN on demo day).
// Run: npm run models:copy
import { copyFileSync, mkdirSync, statSync } from 'node:fs'
import { join } from 'node:path'

const SRC = 'node_modules/@vladmandic/human/models'
const DEST = 'public/models'
// blazeface: detection · facemesh: 468 landmarks (blink) · iris: precise eyelids · faceres: embedding
const MODELS = ['blazeface', 'facemesh', 'iris', 'faceres']

mkdirSync(DEST, { recursive: true })
let total = 0
for (const name of MODELS) {
  for (const ext of ['json', 'bin']) {
    const file = `${name}.${ext}`
    copyFileSync(join(SRC, file), join(DEST, file))
    total += statSync(join(DEST, file)).size
  }
}
console.log(`Copied ${MODELS.length} models to ${DEST}: ${(total / 1024 / 1024).toFixed(2)} MB`)
