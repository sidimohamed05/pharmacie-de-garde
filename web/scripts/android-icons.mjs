// Android launcher icons and splash screens, drawn from design/logo-mark.svg at the exact pixel size
// of every density (never an enlarged small image). Same composition as the PWA icon
// (public/icons/maskable-512.png): white background, logo about 52 % of the height (measured on it).
//
// Needs Playwright with Chromium (not a dependency of the app), from web/:
//   npm i --no-save playwright && npx playwright install chromium && node scripts/android-icons.mjs
import fs from 'node:fs'
import path from 'node:path'
import { chromium } from 'playwright'

const WEB = process.env.DAWAI_WEB ?? path.resolve(path.dirname(new URL(import.meta.url).pathname), '..')
const RES = path.join(WEB, 'android/app/src/main/res')
const SVG = fs.readFileSync(path.join(WEB, '../design/logo-mark.svg'), 'utf8')

// Drawn part of the logo, in its own coordinates (handle with its round end, ring with its stroke, leaf).
const BOX = { cx: 520, cy: 299, h: 493 }
const ICON_RATIO = 0.528 // logo height / icon side, as in the PWA maskable icon (measured)
const SPLASH_RATIO = 0.48 // Android 12+ splash icon: stays inside the 192 dp circle of the 288 dp icon
const DENSITIES = { ldpi: 0.75, mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 }

/** The logo SVG framed so that it takes `ratio` of the height of a square, centred. */
function framed(ratio, source = SVG) {
  const side = BOX.h / ratio
  const viewBox = `${BOX.cx - side / 2} ${BOX.cy - side / 2} ${side} ${side}`
  return source.replace(/viewBox="[^"]*" width="[^"]*" height="[^"]*"/, `viewBox="${viewBox}" width="1000" height="1000"`)
}

// One colour, for the themed icons of Android 13+ (only the alpha counts).
const MONO = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="290 40 460 520" width="460" height="520">
<line x1="572" y1="392" x2="690" y2="510" stroke="#fff" stroke-width="70" stroke-linecap="round"/>
<circle cx="470" cy="290" r="146" fill="none" stroke="#fff" stroke-width="48"/>
<g transform="translate(470,290) rotate(-45)"><rect x="-46" y="-110" width="92" height="220" rx="46" fill="#fff"/></g>
<g transform="translate(588,112) rotate(4)"><path d="M 0 60 C -10 10, 20 -40, 70 -55 C 75 0, 50 50, 0 60 Z" fill="#fff"/></g>
</svg>`

const browser = await chromium.launch()
const page = await browser.newPage()

/** w×h PNG: background (or transparent), optional shape (rounded square / circle), logo square of side min(w,h). */
async function draw(file, { w, h = w, svg, bg = null, shape = null }) {
  await page.setViewportSize({ width: w, height: h })
  const side = Math.min(w, h)
  const radius = shape === 'circle' ? '50%' : shape === 'rounded' ? `${side * 0.2}px` : '0'
  const fill = bg ?? 'transparent'
  await page.setContent(`<html><body style="margin:0;width:${w}px;height:${h}px;display:flex;align-items:center;justify-content:center;background:${shape ? 'transparent' : fill}">
    <div style="width:${shape ? side : w}px;height:${shape ? side : h}px;border-radius:${radius};background:${fill};display:flex;align-items:center;justify-content:center;overflow:hidden">
      <img src="data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')}" style="width:${side}px;height:${side}px"></div></body></html>`)
  await page.waitForFunction(() => [...document.images].every((i) => i.complete))
  fs.mkdirSync(path.dirname(file), { recursive: true })
  await page.screenshot({ path: file, omitBackground: !bg || Boolean(shape) })
}

for (const [name, d] of Object.entries(DENSITIES)) {
  const mip = path.join(RES, `mipmap-${name}`)
  await draw(path.join(mip, 'ic_launcher_foreground.png'), { w: Math.round(108 * d), svg: framed(ICON_RATIO) })
  await draw(path.join(mip, 'ic_launcher_monochrome.png'), { w: Math.round(108 * d), svg: framed(ICON_RATIO, MONO) })
  // Before Android 8 only (minSdk is 26): the visible 72 dp of the adaptive icon.
  await draw(path.join(mip, 'ic_launcher.png'), { w: Math.round(48 * d), svg: framed((ICON_RATIO * 108) / 72), bg: '#FFFFFF', shape: 'rounded' })
  await draw(path.join(mip, 'ic_launcher_round.png'), { w: Math.round(48 * d), svg: framed((ICON_RATIO * 108) / 72), bg: '#FFFFFF', shape: 'circle' })
  fs.rmSync(path.join(mip, 'ic_launcher_background.png'), { force: true })
  if (name !== 'ldpi') await draw(path.join(RES, `drawable-${name}`, 'splash_icon.png'), { w: Math.round(288 * d), svg: framed(SPLASH_RATIO) })
}

// Android 8–11 splash (full-screen images), white, logo 30 % of the short side.
for (const dir of fs.readdirSync(RES).filter((n) => n.startsWith('drawable'))) {
  const file = path.join(RES, dir, 'splash.png')
  if (!fs.existsSync(file)) continue
  const png = fs.readFileSync(file)
  const w = png.readUInt32BE(16), h = png.readUInt32BE(20)
  await draw(file, { w, h, svg: framed(0.3), bg: '#FFFFFF' })
}

// Sources kept in web/assets (1024 / 2732 px).
const ASSETS = path.join(WEB, 'assets')
await draw(path.join(ASSETS, 'icon-foreground.png'), { w: 1024, svg: framed(ICON_RATIO) })
await draw(path.join(ASSETS, 'icon-background.png'), { w: 1024, svg: '<svg xmlns="http://www.w3.org/2000/svg"/>', bg: '#FFFFFF' })
await draw(path.join(ASSETS, 'icon-only.png'), { w: 1024, svg: framed(ICON_RATIO), bg: '#FFFFFF' })
await draw(path.join(ASSETS, 'icon-monochrome.png'), { w: 1024, svg: framed(ICON_RATIO, MONO) })
await draw(path.join(ASSETS, 'splash.png'), { w: 2732, svg: framed(0.2), bg: '#FFFFFF' })
fs.rmSync(path.join(ASSETS, 'splash-dark.png'), { force: true })

await browser.close()
console.log('Android icons and splash written.')
