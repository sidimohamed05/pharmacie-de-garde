// Nouakchott's nine moughataas. Keys match the pharmacies_quartier_check constraint (002).
export const QUARTIERS = [
  'tevragh_zeina',
  'ksar',
  'teyarett',
  'dar_naim',
  'toujounine',
  'sebkha',
  'el_mina',
  'arafat',
  'riyad',
] as const

export type Quartier = (typeof QUARTIERS)[number]

export function isQuartier(value: unknown): value is Quartier {
  return typeof value === 'string' && (QUARTIERS as readonly string[]).includes(value)
}
