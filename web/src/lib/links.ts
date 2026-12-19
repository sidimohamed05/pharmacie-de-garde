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
