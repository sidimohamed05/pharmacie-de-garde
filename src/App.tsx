import { lazy, Suspense, type ComponentType, type LazyExoticComponent } from 'react'
import { supabaseConfigError } from './lib/supabase'
import { ConfigError } from './pages/ConfigError'
import { DesignDemo } from './pages/DesignDemo'

// Temporary dev pages, loaded on demand (Human stays out of the main bundle).
const DEV_PAGES: Record<string, LazyExoticComponent<ComponentType>> = {
  '/dev/face': lazy(() => import('./dev/FaceLab')),
  '/dev/supabase': lazy(() => import('./dev/ConnectionCheck')),
}

function App() {
  const DevPage = DEV_PAGES[window.location.pathname.replace(/\/$/, '')]
  if (DevPage) {
    return (
      <Suspense fallback={null}>
        <DevPage />
      </Suspense>
    )
  }
  if (supabaseConfigError) return <ConfigError message={supabaseConfigError} />
  return <DesignDemo />
}

export default App
