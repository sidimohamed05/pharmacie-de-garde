/**
 * Features that are built but not ready for users. Off unless VITE_FEATURE_AI=1 at build time
 * (Vercel: set the variable, then Redeploy). Every unfinished screen or button checks this one flag.
 */
export const FEATURE_AI = import.meta.env.VITE_FEATURE_AI === '1'
