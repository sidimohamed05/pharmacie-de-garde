import { useAccountKind } from '../../auth/useAccountKind'
import OverviewPage from './OverviewPage'
import { ProHome } from './ProHome'

/** /pro: the pharmacist's home, or, for a viewer account, the summary of the pharmacies it follows (044). */
export function HomeRoute() {
  const { kind } = useAccountKind()
  return kind === 'viewer' ? <OverviewPage /> : <ProHome />
}
