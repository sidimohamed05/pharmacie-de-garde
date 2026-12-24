import { client, fail, failServer } from './client'

/*
 * The viewer (مراقب / group manager) is a separate kind of account (044), chosen at sign-up and never
 * changed by the person. A viewer is linked to pharmacies; every link needs both sides to agree.
 * Server refusals become DataError('rejected') with the key as message (viewer_account,
 * not_viewer_account, pharmacy_not_found, ambiguous_pharmacy, already_linked, already_requested,
 * already_invited, link_not_found, not_your_turn, user_not_found, invalid_code, invalid_phone,
 * invalid_contact, ambiguous_account, daily_limit_reached, not_owner).
 */

export type AccountKind = 'pharmacist' | 'viewer'

/** The kind of the signed-in account (profiles.account_kind, readable by its owner). Pharmacist if unreadable. */
export async function getMyAccountKind(userId: string): Promise<AccountKind> {
  const { data, error } = await client().from('profiles').select('account_kind').eq('id', userId).maybeSingle()
  if (error) fail('getMyAccountKind', error)
  return data?.account_kind === 'viewer' ? 'viewer' : 'pharmacist'
}

export type ViewerLink = {
  link_id: string
  pharmacy_id: string
  name: string
  quartier: string | null
  status: 'pending' | 'active'
  /** active = linked; incoming = the owner invited me (I answer); outgoing = I asked, the owner answers. */
  direction: 'active' | 'incoming' | 'outgoing'
  created_at: string
}

/** The viewer's own list: linked pharmacies, invitations to answer, requests waiting for the owner. */
export async function getMyViewerLinks(): Promise<ViewerLink[]> {
  const { data, error } = await client().rpc('my_viewer_links')
  if (error) failServer('getMyViewerLinks', error)
  return (data as ViewerLink[] | null) ?? []
}

/** The viewer asks to follow a pharmacy: its code (PH-1234 or 1234) or its phone. The owner answers. */
export async function requestViewerLink(target: string): Promise<{ link_id: string; pharmacy_id: string; name: string; quartier: string | null; status: 'pending' | 'active' }> {
  const { data, error } = await client().rpc('request_viewer_link', { p_target: target })
  if (error) failServer('requestViewerLink', error)
  return data as { link_id: string; pharmacy_id: string; name: string; quartier: string | null; status: 'pending' | 'active' }
}

/** The other side accepts (the owner a request, the viewer an invitation). Errors: link_not_found, not_your_turn, already_linked. */
export async function acceptViewerLink(linkId: string): Promise<void> {
  const { error } = await client().rpc('accept_viewer_link', { p_link_id: linkId })
  if (error) failServer('acceptViewerLink', error)
}

/** Refuse, withdraw or unlink: either side, at any time. */
export async function endViewerLink(linkId: string): Promise<void> {
  const { error } = await client().rpc('end_viewer_link', { p_link_id: linkId })
  if (error) failServer('endViewerLink', error)
}

export type PharmacyViewerLink = {
  link_id: string
  viewer_id: string
  name: string | null
  email: string | null
  phone: string | null
  status: 'pending' | 'active'
  /** active = linked; incoming = the viewer asked (the owner answers); outgoing = I invited, waiting for him. */
  direction: 'active' | 'incoming' | 'outgoing'
  created_at: string
}

/** Owner: the viewers of the pharmacy, the requests to answer and the invitations waiting. */
export async function getPharmacyViewerLinks(pharmacyId: string): Promise<PharmacyViewerLink[]> {
  const { data, error } = await client().rpc('pharmacy_viewer_links', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getPharmacyViewerLinks', error)
  return (data as PharmacyViewerLink[] | null) ?? []
}

/**
 * Owner: invites a viewer by phone or e-mail. A pharmacist account is refused (not_viewer_account).
 * If the viewer had already asked, the link opens at once (status 'active').
 */
export async function inviteViewer(pharmacyId: string, contact: string): Promise<{ link_id: string; name: string | null; status: 'pending' | 'active' }> {
  const { data, error } = await client().rpc('invite_viewer', { p_pharmacy_id: pharmacyId, p_contact: contact })
  if (error) failServer('inviteViewer', error)
  return data as { link_id: string; name: string | null; status: 'pending' | 'active' }
}

export type ViewerSettings = { daily_summary: boolean }

export async function getViewerSettings(): Promise<ViewerSettings> {
  const { data, error } = await client().rpc('my_viewer_settings')
  if (error) failServer('getViewerSettings', error)
  return data as ViewerSettings
}

/** Optional daily summary notification (20:00, only the pharmacies with paid access). */
export async function setDailySummary(enabled: boolean): Promise<void> {
  const { error } = await client().rpc('set_daily_summary', { p_enabled: enabled })
  if (error) failServer('setDailySummary', error)
}
