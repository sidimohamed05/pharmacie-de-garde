const ar = {
  appName: 'دوائي',
  language: {
    label: 'اللغة',
    ar: 'العربية',
    fr: 'Français',
    en: 'English',
  },
  status: {
    openNow: 'مفتوحة الآن',
    closed: 'مغلقة',
    unavailable: 'غير متوفر',
  },
  units: {
    meter: 'م',
    kilometer: 'كم',
    currency: 'أوقية',
  },
  demo: {
    title: 'صفحة تجريبية للتصميم',
    colors: 'الألوان',
    typography: 'الخطوط',
    numbers: 'الأرقام',
    statuses: 'الحالات',
    distance: 'المسافة',
    phone: 'الهاتف',
    money: 'مبالغ',
    hours: 'ساعات العمل',
  },
}

export default ar

// Shape every language must follow (same keys, any string values).
type Widen<T> = { [K in keyof T]: T[K] extends string ? string : Widen<T[K]> }
export type Messages = Widen<typeof ar>
