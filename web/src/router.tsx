import type { ComponentType } from 'react'
import { createBrowserRouter, redirect } from 'react-router'
import { RequireAuth } from './auth/RequireAuth'
import { AppLayout } from './layouts/AppLayout'
import { CheckEmail } from './pages/auth/CheckEmail'
import { ForgotPassword } from './pages/auth/ForgotPassword'
import { Login } from './pages/auth/Login'
import { ResetPassword } from './pages/auth/ResetPassword'
import { Signup } from './pages/auth/Signup'
import { CitizenHome } from './pages/citizen/Home'
import { MapPage } from './pages/citizen/MapPage'
import { MedicinePage } from './pages/citizen/MedicinePage'
import { PharmacyPage } from './pages/citizen/PharmacyPage'
import { BookingsPage } from './pages/citizen/BookingsPage'
import { AccountPage } from './pages/citizen/AccountPage'
import { TrackingPage } from './pages/citizen/TrackingPage'
import { NotFound } from './pages/NotFound'
import { CreatePharmacy } from './pages/pro/CreatePharmacy'
import { JoinPharmacy } from './pages/pro/JoinPharmacy'
import { PharmacyCreated } from './pages/pro/PharmacyCreated'
import { ProHome } from './pages/pro/ProHome'
import { AttendancePage, RequestsPage, SettingsPage, StockPage, TeamPage } from './pages/pro/ProSections'
import { SubscriptionPage } from './pages/pro/SubscriptionPage'
import { ProShell } from './pro/ProShell'
import { RouteError } from './pages/RouteError'

// Dev pages are code-split (Human/TensorFlow stays out of the main bundle).
const lazyDefault = (load: () => Promise<{ default: ComponentType }>) => async () => ({
  Component: (await load()).default,
})

// Development pages exist only with `npm run dev`: in a production build this is an empty
// array and the bundler drops the pages entirely (/dev/* then shows "page not found").
const devRoutes = import.meta.env.DEV
  ? [
      { path: '/dev/face', lazy: lazyDefault(() => import('./dev/FaceLab')) },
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
      { path: '/map', Component: MapPage },
      // Old address of the map (links already shared): same medicine, new page.
      { path: '/citizen-old', loader: ({ request }) => redirect(`/map${new URL(request.url).search}`) },
      { path: '/m/:medicineId', Component: MedicinePage },
      { path: '/p/:id', Component: PharmacyPage },
      { path: '/r', Component: BookingsPage },
      { path: '/r/:id', Component: TrackingPage },
      { path: '/account', Component: AccountPage },
      { path: '/login', Component: Login },
      { path: '/signup', Component: Signup },
      { path: '/check-email', Component: CheckEmail },
      { path: '/forgot-password', Component: ForgotPassword },
      { path: '/reset-password', Component: ResetPassword },
      {
        Component: RequireAuth,
        children: [
          {
            // Pharmacist shell (v2.6): membership, navigation, request alerts.
            Component: ProShell,
            children: [
              { path: '/pro', Component: ProHome },
              { path: '/pro/requests', Component: RequestsPage },
              { path: '/pro/stock', Component: StockPage },
              { path: '/pro/stock/import', lazy: lazyDefault(() => import('./pages/pro/ImportPage')) },
              { path: '/pro/stats', lazy: lazyDefault(() => import('./pages/pro/StatsPage')) },
              { path: '/pro/team', Component: TeamPage },
              { path: '/pro/attendance', Component: AttendancePage },
              { path: '/pro/settings', Component: SettingsPage },
              { path: '/pro/subscription', Component: SubscriptionPage },
              { path: '/pro/create', Component: CreatePharmacy },
              { path: '/pro/created', Component: PharmacyCreated },
              { path: '/pro/join', Component: JoinPharmacy },
              // Face screens are code-split: they load Human (TensorFlow) only when opened.
              { path: '/pro/face', lazy: lazyDefault(() => import('./pages/pro/FaceEnroll')) },
              { path: '/pro/clock', lazy: lazyDefault(() => import('./pages/pro/ClockPage')) },
              { path: '/pro/sell', lazy: lazyDefault(() => import('./pages/pro/SellPage')) },
            ],
          },
          // Supervisor pages (v2.9). The server refuses everyone else, whatever the page shows.
          {
            lazy: lazyDefault(() => import('./admin/AdminShell')),
            children: [
              { path: '/admin', loader: () => redirect('/admin/registry') },
              { path: '/admin/registry', lazy: lazyDefault(() => import('./pages/admin/RegistryPage')) },
              { path: '/admin/medicines', lazy: lazyDefault(() => import('./pages/admin/MedicinesPage')) },
              { path: '/admin/subscriptions', lazy: lazyDefault(() => import('./pages/admin/SubscriptionsPage')) },
            ],
          },
        ],
      },
      ...devRoutes,
      { path: '*', Component: NotFound },
    ],
  },
])
