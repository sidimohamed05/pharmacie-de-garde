# Dawaï v2 — Design system

Source of truth for the v2 UI (web + Flutter). Mockups: `mockups/*.dc.html` (HTML with inline styles — read the markup for exact sizes/colors; ignore `support.js`, `<x-dc>`, `<helmet>` wrappers). Screenshots: `screens/*.png`.

## Colors
| Token | Hex | Use |
|---|---|---|
| navy | #0B2E59 | headers, primary text, dark buttons, bottom nav |
| navy-deep | #06182F | camera screen background |
| teal | #16B3A3 | brand accent, checks, FAB |
| teal-dark (text) | #0B7A6E | teal text on light bg (contrast-safe) |
| teal-soft | #E6F7F5 | chips, soft buttons |
| leaf | #4CC25A | decorative blobs only |
| lime | #E3F34A | main CTA (احجز), highlights, active nav item |
| bg | #EEF3F6 | app background, inputs |
| surface | #FFFFFF | cards |
| muted text | #5B7086 | secondary text |
| border | #D6E2EA | |
| warn bg / text | #FFF4D6 / #8A5A00 | limited stock, unclear |
| danger | #B42318 | cancel |

## Type
- Headings: **Cairo 800** (h1 26–30px, h2 18–20px)
- Body/UI: **IBM Plex Sans Arabic** 400/500/600 (13–16px)
- RTL by default; Latin product names stay LTR.

## Shape & depth
- Cards radius 20–24px; big hero cards 28px; buttons 14–18px; chips pill.
- Hero card overlaps the navy header by ~48–64px with shadow `0 18px 40px rgba(11,46,89,.16)`.
- Header: navy with 1–2 large blurred-looking circles (teal/leaf, opacity .25–.35) — no gradients washes.
- Touch targets ≥ 44px. Icons: stroke SVG (lucide-style), never emoji.

## Key components
- Floating search card with barcode button + category chips
- 4-shortcut grid (58px rounded tiles)
- Pharmacy row: distance tile + name + status (word + icon) + directions button
- Floating navy bottom nav with centre teal FAB «صوّر وصفتك»
- Sticky bottom action bar with lime CTA
- Reservation code card + vertical step timeline

## Screens
1. Main — home (citizen)
2. Medicine — search result + reserve
3. Camera — prescription scan (photo deleted after read; human verification note)
4. Tracking — reservation status
5. Map — day map (`Map.dc.html`; colors switch with the `night` prop)
6. MapNight — same map, night palette (imports Map with night=true): navy land, glowing pins
7. ProLogin — pharmacist sign-in (navy hero, floating form, lime submit, «الدخول بالوجه»)
8. ProHome — pharmacist dashboard (status in header + check-out, new-reservation lime card on top, 3 stats, quick actions, bottom nav with centre face check-in FAB)

## Map pins
- Nearest open: big lime pin, navy border, pulsing ring (respect prefers-reduced-motion)
- Open: teal pin with white cross
- Closed: small grey pin
- User: blue dot with halo
- Note: `<img src="/_blob/...">` in mockups = logo-mark.svg
