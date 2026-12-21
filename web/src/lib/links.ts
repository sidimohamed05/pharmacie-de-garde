// Outside links (WhatsApp, phone, directions). Pure functions, no data access.

function digitsOnly(phone: string): string {
  return phone.replace(/\D/g, '')
}

/** wa.me link with a ready-made message. Numbers are stored as +222XXXXXXXX. */
export function whatsappUrl(number: string, message: string): string {
  return `https://wa.me/${digitsOnly(number)}?text=${encodeURIComponent(message)}`
}

export function telUrl(number: string): string {
  return `tel:+${digitsOnly(number)}`
}

/** Google Maps directions to the pharmacy (falls back to its saved Maps link). */
export function directionsUrl(p: { lat: number | null; lng: number | null; maps_url: string | null }): string | null {
  if (p.lat != null && p.lng != null) return `https://www.google.com/maps/dir/?api=1&destination=${p.lat},${p.lng}`
  return p.maps_url
}

/**
 * Opens the phone's maps app on the pharmacy (geo: on Android, where Google Maps answers it and
 * works with an offline area of Nouakchott); elsewhere the Google Maps link.
 */
export function mapsAppUrl(p: { lat: number | null; lng: number | null; maps_url: string | null; name: string }, android: boolean): string | null {
  if (p.lat == null || p.lng == null) return p.maps_url
  if (android) return `geo:${p.lat},${p.lng}?q=${p.lat},${p.lng}(${encodeURIComponent(p.name)})`
  return `https://www.google.com/maps/search/?api=1&query=${p.lat},${p.lng}`
}
