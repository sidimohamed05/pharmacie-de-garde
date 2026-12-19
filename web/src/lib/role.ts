import { readStorage, writeStorage } from './storage'

export type Role = 'citizen' | 'pharmacist'

const ROLE_KEY = 'dawai.role'

export function getRole(): Role | null {
  const value = readStorage(ROLE_KEY)
  return value === 'citizen' || value === 'pharmacist' ? value : null
}

export function setRole(role: Role): void {
  writeStorage(ROLE_KEY, role)
}

export function homePathFor(role: Role): string {
  return role === 'citizen' ? '/citizen' : '/pro'
}
