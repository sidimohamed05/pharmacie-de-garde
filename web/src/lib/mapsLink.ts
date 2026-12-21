// Reading a Google Maps link: the very same code as the Edge Function resolve-maps-link (one source).
// Long links are read here, in the browser; only short goo.gl links need the server (redirect + CORS).
export { extractCoordinates, isAllowedUrl, isShortLink } from '../../../supabase/functions/resolve-maps-link/resolve.ts'
