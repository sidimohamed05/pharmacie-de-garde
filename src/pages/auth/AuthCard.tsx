import type { ReactNode } from 'react'

export function AuthCard({ title, children }: { title: string; children: ReactNode }) {
  return (
    <main className="mx-auto w-full max-w-md px-4 py-8">
      <section className="flex flex-col gap-5 rounded-lg border border-line bg-surface p-5">
        <h1 className="text-xl font-semibold">{title}</h1>
        {children}
      </section>
    </main>
  )
}

export function AuthLinks({ children }: { children: ReactNode }) {
  return <div className="flex flex-col gap-2 border-t border-line pt-4 text-sm">{children}</div>
}
