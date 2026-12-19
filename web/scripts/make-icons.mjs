// Writes public/apple-touch-icon.png (180×180) from the same drawing as public/favicon.svg.
// No dependency: shapes are rasterised with 4×4 supersampling and encoded with node:zlib.
// iOS rounds the corners itself, so the square is full-bleed here. Run: node scripts/make-icons.mjs
import { writeFileSync } from 'node:fs'
import { crc32, deflateSync } from 'node:zlib'

const SIZE = 180
const PRIMARY = [0x0f, 0x5a, 0x3f]
const ACCENT = [0x3d, 0xbe, 0x8b]
const scale = SIZE / 32
// Cross from favicon.svg (viewBox 32): two round-capped strokes, width 5.5.
const half = (5.5 / 2) * scale
const segments = [
  [16, 8.5, 16, 23.5],
  [8.5, 16, 23.5, 16],
].map((s) => s.map((v) => v * scale))

function distToSegment(px, py, [x1, y1, x2, y2]) {
  const dx = x2 - x1
  const dy = y2 - y1
  const t = Math.max(0, Math.min(1, ((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy)))
  return Math.hypot(px - (x1 + t * dx), py - (y1 + t * dy))
}

const N = 4
const raw = Buffer.alloc(SIZE * (SIZE * 3 + 1))
for (let y = 0; y < SIZE; y++) {
  raw[y * (SIZE * 3 + 1)] = 0 // filter: none
  for (let x = 0; x < SIZE; x++) {
    let cover = 0
    for (let sy = 0; sy < N; sy++)
      for (let sx = 0; sx < N; sx++) {
        const px = x + (sx + 0.5) / N
        const py = y + (sy + 0.5) / N
        if (segments.some((s) => distToSegment(px, py, s) <= half)) cover++
      }
    const a = cover / (N * N)
    const o = y * (SIZE * 3 + 1) + 1 + x * 3
    for (let c = 0; c < 3; c++) raw[o + c] = Math.round(PRIMARY[c] * (1 - a) + ACCENT[c] * a)
  }
}

function chunk(type, data) {
  const len = Buffer.alloc(4)
  len.writeUInt32BE(data.length)
  const body = Buffer.concat([Buffer.from(type, 'ascii'), data])
  const crc = Buffer.alloc(4)
  crc.writeUInt32BE(crc32(body))
  return Buffer.concat([len, body, crc])
}

const ihdr = Buffer.alloc(13)
ihdr.writeUInt32BE(SIZE, 0)
ihdr.writeUInt32BE(SIZE, 4)
ihdr[8] = 8 // bit depth
ihdr[9] = 2 // RGB
const png = Buffer.concat([
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
  chunk('IHDR', ihdr),
  chunk('IDAT', deflateSync(raw, { level: 9 })),
  chunk('IEND', Buffer.alloc(0)),
])
writeFileSync(new URL('../public/apple-touch-icon.png', import.meta.url), png)
console.log('public/apple-touch-icon.png', png.length, 'bytes')
