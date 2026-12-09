import { lazy, Suspense } from 'react'
import { DesignDemo } from './pages/DesignDemo'

// Temporary dev page, loaded on demand so Human stays out of the main bundle.
const FaceLab = lazy(() => import('./dev/FaceLab'))

function App() {
  if (window.location.pathname === '/dev/face') {
    return (
      <Suspense fallback={null}>
        <FaceLab />
      </Suspense>
    )
  }
  return <DesignDemo />
}

export default App
