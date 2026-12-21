// Local tests of the pure logic: node --test supabase/functions/resolve-maps-link/resolve.test.ts
// (Node ≥ 23 runs TypeScript directly). No network: fetch is faked.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { expandUrl, extractCoordinates, isAllowedUrl, isShortLink, MAX_REDIRECTS } from './resolve.ts'

const near = (got: { lat: number; lng: number } | null, lat: number, lng: number) => {
  assert.ok(got, 'no coordinates')
  assert.ok(Math.abs(got.lat - lat) < 1e-4 && Math.abs(got.lng - lng) < 1e-4, `${got.lat},${got.lng} ≠ ${lat},${lng}`)
}

test('share button link (2026): /maps/search/lat,+lng', () => {
  // Where https://maps.app.goo.gl/mJBrC3yskPYcGJY67 redirected on 2026-12-21.
  near(extractCoordinates('https://www.google.com/maps/search/18.053518,+-15.931543/data=!18m1!1e1?entry=tts&g_ep=EgoyMDI2MTIxNi4wIPu8ASoASAFQAw%3D%3D&skid=201bee63-995b-450d-b35d-826bedd7ef7a'), 18.053518, -15.931543)
  near(extractCoordinates('https://www.google.com/maps/search/18.053518,%20-15.931543'), 18.053518, -15.931543)
  near(extractCoordinates('https://www.google.com/maps/place/18.0535,-15.9315/'), 18.0535, -15.9315)
})

test('other long forms', () => {
  near(extractCoordinates('https://www.google.com/maps/place/Pharmacie+Paris/@18.1,-15.9,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x1!8m2!3d18.1086875!4d-15.9802344'), 18.1086875, -15.9802344)
  near(extractCoordinates('https://maps.google.com/?q=18.0761125,-15.9552969'), 18.0761125, -15.9552969)
  near(extractCoordinates('https://www.google.com/maps?ll=18.08,-15.97&z=16'), 18.08, -15.97)
  near(extractCoordinates('https://www.google.com/maps/@18.0858,-15.9785,15z'), 18.0858, -15.9785)
  near(extractCoordinates('18.0858, -15.9785'), 18.0858, -15.9785)
  // Plus code near Nouakchott (short code completed around the city).
  const plus = extractCoordinates('https://www.google.com/maps/place/4259%2BFWC+Pharmacie/data=!4m2')
  assert.ok(plus && Math.abs(plus.lat - 18.1) < 0.2 && Math.abs(plus.lng + 15.95) < 0.2, JSON.stringify(plus))
  assert.equal(extractCoordinates('https://www.google.com/maps/place/Pharmacie+Sans+Coordonnees'), null)
})

test('strict allowlist', () => {
  for (const ok of [
    'https://maps.app.goo.gl/mJBrC3yskPYcGJY67',
    'https://goo.gl/maps/abc123',
    'https://www.google.com/maps/place/x',
    'https://google.com/maps?q=1,2',
    'https://www.google.mr/maps/@1,2,3z',
    'https://maps.google.fr/?q=1,2',
  ]) assert.ok(isAllowedUrl(ok), ok)
  for (const bad of [
    'http://maps.app.goo.gl/x',                 // not https
    'https://maps.app.goo.gl/',                 // nothing to open
    'https://goo.gl/abc',                       // goo.gl outside /maps
    'https://www.google.com/search?q=x',        // google but not maps
    'https://www.google.com/url?q=https://evil.example',
    'https://google.com.evil.example/maps',
    'https://evil.example/maps.app.goo.gl/x',
    'https://user@maps.app.goo.gl/x',
    'https://maps.app.goo.gl:8443/x',
    'https://127.0.0.1/maps',
    'javascript:alert(1)',
    'not a url',
  ]) assert.ok(!isAllowedUrl(bad), bad)
  assert.ok(isShortLink('https://maps.app.goo.gl/x') && isShortLink('https://goo.gl/maps/x'))
  assert.ok(!isShortLink('https://www.google.com/maps/@1,2,3z') && !isShortLink('https://goo.gl/x'))
})

test('redirects: followed on allowed hosts only, at most 5', async () => {
  const hops: string[] = []
  const chain = (to: (n: number) => string) =>
    (async (url: string) => {
      hops.push(url)
      return new Response(null, { status: 302, headers: { location: to(hops.length) } })
    }) as unknown as typeof fetch

  // goo.gl → google.com/maps: stops there (never fetches Google Maps pages).
  hops.length = 0
  const final = await expandUrl('https://maps.app.goo.gl/x', chain(() => 'https://www.google.com/maps/search/18.05,+-15.93/'))
  assert.equal(final, 'https://www.google.com/maps/search/18.05,+-15.93/')
  assert.equal(hops.length, 1)

  // A redirect elsewhere is refused.
  hops.length = 0
  await assert.rejects(expandUrl('https://maps.app.goo.gl/x', chain(() => 'https://evil.example/')), /redirect_not_allowed/)

  // A loop of short links: at most MAX_REDIRECTS requests.
  hops.length = 0
  await expandUrl('https://maps.app.goo.gl/a', chain((n) => `https://maps.app.goo.gl/${n}`))
  assert.equal(hops.length, MAX_REDIRECTS)
})
