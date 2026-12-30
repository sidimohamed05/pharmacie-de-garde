import type { ComponentType } from 'react'
import { createBrowserRouter, redirect } from 'react-router'
import { AppLayout } from './layouts/AppLayout'
import { CitizenHome } from './pages/citizen/Home'
import { NotFound } from './pages/NotFound'
import { RouteError } from './pages/RouteError'

/*
 * Only the citizen home is in the first download. Every other page is its own file, fetched when it is
 * opened (and kept by the service worker for use offline): the map (Leaflet), the pharmacist side,
 * the supervisor side, and barcode (ZXing) screens.
 */

const RELOADED_AT = 'dawai-chunk-reload'

/**
 * A new version was published while this tab was open: the old page asks for files that no longer
 * exist. Reload once to get the new version; if it fails again right after, show the error page.
 */
async function importOrReload<T>(load: () => Promise<T>): Promise<T> {
  try {
    return await load()
  } catch (error) {
    let last = 0
    try {
      last = Number(sessionStorage.getItem(RELOADED_AT) ?? 0)
      if (Date.now() - last > 10_000) sessionStorage.setItem(RELOADED_AT, String(Date.now()))
    } catch {
      last = Date.now() // no storage: never loop
    }
    if (Date.now() - last > 10_000 && navigator.onLine) {
      window.location.reload()
      return new Promise<T>(() => undefined)
    }
    throw error
  }
}

const lazyDefault = (load: () => Promise<{ default: ComponentType }>) => async () => ({
  Component: (await importOrReload(load)).default,
})
/** Same for a page exported by name: `lazyNamed(() => import('./x'), 'Page')`. */
const lazyNamed =
  <M extends Record<string, unknown>>(load: () => Promise<M>, name: keyof M & string) =>
  async () => ({ Component: (await importOrReload(load))[name] as ComponentType })

// Development pages exist only with `npm run dev`: in a production build this is an empty
// array and the bundler drops the pages entirely (/dev/* then shows "page not found").
const devRoutes = import.meta.env.DEV
  ? [
      { path: '/dev/supabase', lazy: lazyDefault(() => import('./dev/ConnectionCheck')) },
      { path: '/dev/ui', lazy: lazyDefault(() => import('./dev/UiKit')) },
    ]
  : []

export const router = createBrowserRouter([
  {
    Component: AppLayout,
    errorElement: <RouteError />,
    children: [
      { path: '/', Component: CitizenHome },
      // Old addresses: the app opens on the citizen home, without a role choice.
      { path: '/welcome', loader: () => redirect('/') },
      { path: '/citizen', loader: () => redirect('/') },
      { path: '/map', lazy: lazyNamed(() => import('./pages/citizen/MapPage'), 'MapPage') },
      // Old address of the map (links already shared): same medicine, new page.
      { path: '/citizen-old', loader: ({ request }) => redirect(`/map${new URL(request.url).search}`) },
      { path: '/m/:medicineId', lazy: lazyNamed(() => import('./pages/citizen/MedicinePage'), 'MedicinePage') },
      { path: '/p/:id', lazy: lazyNamed(() => import('./pages/citizen/PharmacyPage'), 'PharmacyPage') },
      { path: '/r', lazy: lazyNamed(() => import('./pages/citizen/BookingsPage'), 'BookingsPage') },
      { path: '/r/:id', lazy: lazyNamed(() => import('./pages/citizen/TrackingPage'), 'TrackingPage') },
      { path: '/account', lazy: lazyNamed(() => import('./pages/citizen/AccountPage'), 'AccountPage') },
      { path: '/login', lazy: lazyNamed(() => import('./pages/auth/Login'), 'Login') },
      { path: '/signup', lazy: lazyNamed(() => import('./pages/auth/Signup'), 'Signup') },
      { path: '/privacy', lazy: lazyNamed(() => import('./pages/Privacy'), 'Privacy') },
      { path: '/delete-account', lazy: lazyNamed(() => import('./pages/DeleteAccountPage'), 'DeleteAccountPage') },
      { path: '/check-email', lazy: lazyNamed(() => import('./pages/auth/CheckEmail'), 'CheckEmail') },
      { path: '/forgot-password', lazy: lazyNamed(() => import('./pages/auth/ForgotPassword'), 'ForgotPassword') },
      { path: '/reset-password', lazy: lazyNamed(() => import('./pages/auth/ResetPassword'), 'ResetPassword') },
      {
        lazy: lazyNamed(() => import('./auth/RequireAuth'), 'RequireAuth'),
        children: [
          {
            // Pharmacist shell (v2.6): membership, navigation, request alerts.
            lazy: lazyNamed(() => import('./pro/ProShell'), 'ProShell'),
            children: [
              { path: '/pro', lazy: lazyNamed(() => import('./pages/pro/HomeRoute'), 'HomeRoute') },
              { path: '/pro/links', lazy: lazyNamed(() => import('./pages/pro/ViewerPages'), 'ViewerLinksPage') },
              { path: '/pro/pharmacy', lazy: lazyNamed(() => import('./pages/pro/ViewerPages'), 'ViewerPharmacyPage') },
              { path: '/pro/requests', lazy: lazyNamed(() => import('./pages/pro/ProSections'), 'RequestsPage') },
              { path: '/pro/stock', lazy: lazyNamed(() => import('./pages/pro/ProSections'), 'StockPage') },
              { path: '/pro/stock/import', lazy: lazyDefault(() => import('./pages/pro/ImportPage')) },
              { path: '/pro/stock/bgte', loader: () => redirect('/pro/stock/import') },
              { path: '/pro/expiry', lazy: lazyDefault(() => import('./pages/pro/ExpiryPage')) },
              { path: '/pro/transactions', lazy: lazyDefault(() => import('./pages/pro/TransactionsPage')) },
              { path: '/pro/cash', lazy: lazyDefault(() => import('./pages/pro/CashPage')) },
              { path: '/pro/suppliers', lazy: lazyDefault(() => import('./pages/pro/SuppliersPage')) },
              { path: '/pro/suppliers/:id', lazy: lazyDefault(() => import('./pages/pro/StatementPage')) },
              { path: '/pro/customers', lazy: lazyDefault(() => import('./pages/pro/CustomersPage')) },
              { path: '/pro/customers/:id', lazy: lazyDefault(() => import('./pages/pro/CustomerStatementPage')) },
              { path: '/pro/money', lazy: lazyDefault(() => import('./pages/pro/MoneyPage')) },
              { path: '/pro/money/import', lazy: lazyDefault(() => import('./pages/pro/GtiPage')) },
              // Old address of the same page.
              { path: '/pro/money/gti', loader: () => redirect('/pro/money/import') },
              { path: '/pro/purchases', lazy: lazyDefault(() => import('./pages/pro/PurchasesPage')) },
              { path: '/pro/purchases/:id', lazy: lazyDefault(() => import('./pages/pro/PurchasePage')) },
              { path: '/pro/stats', lazy: lazyDefault(() => import('./pages/pro/StatsPage')) },
              { path: '/pro/team', lazy: lazyNamed(() => import('./pages/pro/ProSections'), 'TeamPage') },
              { path: '/pro/attendance', lazy: lazyNamed(() => import('./pages/pro/ProSections'), 'AttendancePage') },
              { path: '/pro/settings', lazy: lazyNamed(() => import('./pages/pro/ProSections'), 'SettingsPage') },
              { path: '/pro/subscription', lazy: lazyNamed(() => import('./pages/pro/SubscriptionPage'), 'SubscriptionPage') },
              { path: '/pro/create', lazy: lazyNamed(() => import('./pages/pro/CreatePharmacy'), 'CreatePharmacy') },
              { path: '/pro/created', lazy: lazyNamed(() => import('./pages/pro/PharmacyCreated'), 'PharmacyCreated') },
              { path: '/pro/overview', lazy: lazyDefault(() => import('./pages/pro/OverviewPage')) },
              { path: '/pro/join', lazy: lazyNamed(() => import('./pages/pro/JoinPharmacy'), 'JoinPharmacy') },
              { path: '/pro/clock', lazy: lazyDefault(() => import('./pages/pro/ClockPage')) },
              { path: '/pro/sell', lazy: lazyDefault(() => import('./pages/pro/SellPage')) },
              { path: '/pro/sell/recent', lazy: lazyNamed(() => import('./pages/pro/TransactionsPage'), 'RecentSalesPage') },
            ],
          },
        ],
      },
      // Supervisor pages (v2.9, 035): own sign-in + second step inside the shell, no RequireAuth (the visitor sees the
      // supervisor login, not the pharmacist one). The server refuses everyone else, whatever the page shows.
      {
        lazy: lazyDefault(() => import('./admin/AdminShell')),
        children: [
          { path: '/admin', lazy: lazyDefault(() => import('./pages/admin/DashboardPage')) },
          { path: '/admin/pharmacies', lazy: lazyDefault(() => import('./pages/admin/PharmaciesPage')) },
          { path: '/admin/pharmacies/:id', lazy: lazyDefault(() => import('./pages/admin/PharmacyDetailPage')) },
          { path: '/admin/pharmacies/:id/bgte', lazy: lazyDefault(() => import('./pages/admin/BgtePage')) },
          { path: '/admin/pharmacies/:id/items', lazy: lazyDefault(() => import('./pages/admin/PharmacyItemsPage')) },
          { path: '/admin/accounts', lazy: lazyDefault(() => import('./pages/admin/AccountsPage')) },
          { path: '/admin/accounts/:id', lazy: lazyDefault(() => import('./pages/admin/AccountPage')) },
          { path: '/admin/registry', lazy: lazyDefault(() => import('./pages/admin/RegistryPage')) },
          { path: '/admin/medicines', lazy: lazyDefault(() => import('./pages/admin/MedicinesPage')) },
          { path: '/admin/barcodes', lazy: lazyDefault(() => import('./pages/admin/BarcodesPage')) },
          { path: '/admin/unregistered', lazy: lazyDefault(() => import('./pages/admin/UnregisteredPage')) },
          { path: '/admin/suppliers', lazy: lazyDefault(() => import('./pages/admin/SuppliersDirectoryPage')) },
          { path: '/admin/subscriptions', lazy: lazyDefault(() => import('./pages/admin/SubscriptionsPage')) },
          { path: '/admin/payments', lazy: lazyDefault(() => import('./pages/admin/PaymentsPage')) },
          { path: '/admin/audit', lazy: lazyDefault(() => import('./pages/admin/AuditPage')) },
          { path: '/admin/security', lazy: lazyDefault(() => import('./pages/admin/SecurityPage')) },
        ],
      },
      ...devRoutes,
      { path: '*', Component: NotFound },
    ],
  },
])
