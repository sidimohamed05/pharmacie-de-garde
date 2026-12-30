/** The addresses of the « Finance » section: one entry in the navigation, tabs on the pages (FinanceTabs). */
export const FINANCE_PATHS = ['/pro/transactions', '/pro/cash', '/pro/money', '/pro/customers']

export const isFinancePath = (pathname: string) => FINANCE_PATHS.some((p) => pathname.startsWith(p))
