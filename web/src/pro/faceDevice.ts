import { useCallback, useEffect, useState } from 'react'
import { getFaceStatus, type FaceDevice, type FaceDeviceKind } from '../data'
import { useLiveQuery } from '../hooks/useLiveQuery'
import { readStorage, writeStorage } from '../lib/storage'

/*
 * Face devices (017): the references are kept per device. A device is a random id stored in this
 * browser: it says nothing about the person, and clearing the browser data makes a new "device".
 */

const ID_KEY = 'dawai.face-device'
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
let cachedId: string | null = null

/** This browser's device id, created at the first use (memory only if the storage is blocked). */
export function faceDeviceId(): string {
  if (cachedId) return cachedId
  const stored = readStorage(ID_KEY)
  if (stored && UUID.test(stored)) return (cachedId = stored)
  cachedId = crypto.randomUUID()
  writeStorage(ID_KEY, cachedId)
  return cachedId
}

export function faceDeviceKind(): FaceDeviceKind {
  const ua = navigator.userAgent
  if (/Android|iPhone|iPad|iPod|Mobile/i.test(ua)) return 'phone'
  // iPadOS presents itself as a Mac, but no Mac has a touch screen.
  return /Macintosh/.test(ua) && navigator.maxTouchPoints > 1 ? 'phone' : 'computer'
}

export function hasThisDevice(devices: FaceDevice[]): boolean {
  return devices.some((d) => d.device_id === faceDeviceId())
}

/* --- "A device was added" alert: the registrations this browser has already shown to the user --- */

const SEEN_EVENT = 'dawai:face-seen'
const SEEN_MAX = 50
const seenKey = (userId: string) => `dawai.face-seen.${userId}`
// With the date: registering again on a known device is also worth an alert.
const entryOf = (d: FaceDevice) => `${d.device_id ?? 'old'}@${d.enrolled_at}`

function readSeen(userId: string): string[] | null {
  try {
    const list: unknown = JSON.parse(readStorage(seenKey(userId)) ?? 'null')
    return Array.isArray(list) ? list.filter((x): x is string => typeof x === 'string') : null
  } catch {
    return null
  }
}

export function markFaceDevicesSeen(userId: string, devices: FaceDevice[]): void {
  const all = new Set([...(readSeen(userId) ?? []), ...devices.map(entryOf)])
  writeStorage(seenKey(userId), JSON.stringify([...all].slice(-SEEN_MAX)))
  window.dispatchEvent(new Event(SEEN_EVENT))
}

/**
 * Registrations made elsewhere since this browser last showed the list. The first time a browser
 * sees the list there is nothing to compare with: it is remembered silently.
 */
export function useNewFaceDevices(userId: string | undefined): { devices: FaceDevice[]; dismiss: () => void } {
  const q = useLiveQuery(userId ? `face-devices-${userId}` : null, getFaceStatus, undefined, 5 * 60_000)
  const devices = q.state === 'ok' ? q.data.devices : null
  const [, refresh] = useState(0)

  useEffect(() => {
    const onSeen = () => refresh((n) => n + 1)
    window.addEventListener(SEEN_EVENT, onSeen)
    return () => window.removeEventListener(SEEN_EVENT, onSeen)
  }, [])

  useEffect(() => {
    if (userId && devices && readSeen(userId) === null) markFaceDevicesSeen(userId, devices)
  }, [userId, devices])

  const dismiss = useCallback(() => {
    if (userId && devices) markFaceDevicesSeen(userId, devices)
  }, [userId, devices])

  const seen = userId ? readSeen(userId) : null
  const fresh =
    devices && seen ? devices.filter((d) => d.device_id !== faceDeviceId() && !seen.includes(entryOf(d))) : []
  return { devices: fresh, dismiss }
}
