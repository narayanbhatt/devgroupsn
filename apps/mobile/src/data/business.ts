/**
 * Businesses on Digitell: registering one, joining one as a customer, and the staff side
 * of inviting customers and team members. Every write goes through a database function,
 * which checks the person's role and explains any refusal in plain words.
 */
import type { CustomerType, StaffRole } from '@/lib/auth';
import { friendlyError } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

function db() {
  if (!supabase) throw new Error('This needs the app to be connected to the server.');
  return supabase;
}

/** Runs a database function and turns a refusal into a message the person can act on. */
async function call<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db().rpc(fn, args);
  if (error) throw new Error(friendlyError(error));
  return data as T;
}

// --------------------------------------------------------------------------- the business itself

export interface BusinessCard {
  id: string;
  name: string;
  legalName: string | null;
  phone: string | null;
  email: string | null;
  address: string | null;
  gstin: string | null;
  paymentDetails: Record<string, unknown>;
}

export async function fetchBusiness(id: string): Promise<BusinessCard | null> {
  const { data, error } = await db()
    .from('businesses')
    .select('id, name, legal_name, phone, email, address_line1, address_line2, city, state, pincode, gstin, payment_details')
    .eq('id', id)
    .maybeSingle();
  if (error) throw new Error('Unable to load the business’s details.');
  if (!data) return null;
  const place = [data.city, data.state].filter(Boolean).join(', ');
  return {
    id: data.id,
    name: data.name,
    legalName: data.legal_name,
    phone: data.phone,
    email: data.email,
    address: [data.address_line1, data.address_line2, [place, data.pincode].filter(Boolean).join(' – ')].filter(Boolean).join(', ') || null,
    gstin: data.gstin,
    paymentDetails: (data.payment_details as Record<string, unknown>) ?? {},
  };
}

/** The letterhead on a quotation PDF. */
export function letterhead(b: BusinessCard | null) {
  return {
    name: b?.legalName || b?.name || '',
    address: b?.address ?? undefined,
    phone: b?.phone ?? undefined,
    email: b?.email ?? undefined,
    gstin: b?.gstin ?? undefined,
  };
}

export interface BusinessApplication {
  name: string;
  category: string;
  phone: string;
  city: string;
  state: string;
  pincode: string;
  gstin: string;
  defaultLocale: 'en' | 'hi';
  /** Also buy from the shops the person already buys from, as this business. */
  bringSuppliers: boolean;
}

/** Sends a new business to Digitell for approval. Returns its id. */
export function applyForBusiness(a: BusinessApplication): Promise<string> {
  return call('apply_for_business', {
    details: {
      name: a.name,
      category: a.category,
      phone: a.phone,
      city: a.city,
      state: a.state,
      pincode: a.pincode,
      gstin: a.gstin,
      default_locale: a.defaultLocale,
      bring_suppliers: a.bringSuppliers,
    },
  });
}

export function resubmitBusiness(businessId: string, note: string): Promise<void> {
  return call('resubmit_business', { b: businessId, note: note.trim() || null });
}

// --------------------------------------------------------------------------- joining as a customer

export function acceptInvite(inviteId: string, asBusiness: string | null = null): Promise<{ status: string }> {
  return call('accept_invite', { inv: inviteId, as_business: asBusiness });
}

export function declineInvite(inviteId: string): Promise<void> {
  return call('decline_invite', { inv: inviteId });
}

export interface CodePreview {
  businessId: string;
  name: string;
  city: string | null;
  requiresApproval: boolean;
  alreadyCustomer: boolean;
}

/** Invite codes are 8 letters and digits; people often type them with spaces or dashes. */
export const cleanCode = (code: string) => code.toUpperCase().replace(/[^A-Z0-9]/g, '');

export async function previewCode(code: string): Promise<CodePreview> {
  const r = await call<{ business_id: string; name: string; city?: string; requires_approval: boolean; already_customer: boolean }>(
    'preview_invite_code',
    { code: cleanCode(code) },
  );
  return {
    businessId: r.business_id,
    name: r.name,
    city: r.city ?? null,
    requiresApproval: r.requires_approval,
    alreadyCustomer: r.already_customer,
  };
}

/** Returns joined, requested (the business must approve) or already_customer. */
export async function joinWithCode(code: string, message: string, asBusiness: string | null): Promise<'joined' | 'requested' | 'already_customer'> {
  const r = await call<{ status: 'joined' | 'requested' | 'already_customer' }>('join_with_code', {
    code: cleanCode(code),
    message: message.trim() || null,
    as_business: asBusiness,
  });
  return r.status;
}

export function leaveBusiness(businessId: string, asBusiness: string | null): Promise<void> {
  return call('leave_business', { b: businessId, as_business: asBusiness });
}

// --------------------------------------------------------------------------- staff: customers

export type CustomerLinkStatus = 'active' | 'left' | 'blocked';

export interface CustomerRow {
  userId: string;
  name: string | null;
  phone: string | null;
  email: string | null;
  customerType: CustomerType | null;
  status: CustomerLinkStatus;
  joinedAt: string;
}

export async function listCustomers(businessId: string, search: string, status: CustomerLinkStatus): Promise<CustomerRow[]> {
  const rows = await call<any[]>('list_customers', { b: businessId, search: search.trim() || null, only_status: status, page_size: 100 });
  return rows.map((r) => ({
    userId: r.user_id,
    name: r.name,
    phone: r.phone,
    email: r.email,
    customerType: r.customer_type,
    status: r.status,
    joinedAt: r.joined_at,
  }));
}

/** Invites match the number (or email) the person signs in with. */
export function inviteCustomer(businessId: string, phone: string, email: string, name: string, locale: 'en' | 'hi'): Promise<string> {
  return call('invite_customer', { b: businessId, phone: phone.trim() || null, email: email.trim() || null, name: name.trim() || null, locale });
}

export function setCustomerStatus(businessId: string, userId: string, status: CustomerLinkStatus): Promise<void> {
  return call('set_customer_status', { b: businessId, customer: userId, new_status: status });
}

export interface InviteLink {
  id: string;
  code: string;
  label: string | null;
  requiresApproval: boolean;
  useCount: number;
  maxUses: number | null;
  expiresAt: string | null;
}

export async function listInviteLinks(businessId: string): Promise<InviteLink[]> {
  const { data, error } = await db()
    .from('invite_links')
    .select('id, code, label, requires_approval, use_count, max_uses, expires_at')
    .eq('business_id', businessId)
    .is('revoked_at', null)
    .order('created_at', { ascending: false });
  if (error) throw new Error('Unable to load your join codes.');
  const now = Date.now();
  return data
    .filter((l) => (!l.expires_at || Date.parse(l.expires_at) > now) && (l.max_uses == null || l.use_count < l.max_uses))
    .map((l) => ({
      id: l.id,
      code: l.code,
      label: l.label,
      requiresApproval: l.requires_approval,
      useCount: l.use_count,
      maxUses: l.max_uses,
      expiresAt: l.expires_at,
    }));
}

/** A code customers type in the app (or scan) to ask to join. Staff approve each request. */
export async function createInviteLink(businessId: string, label: string): Promise<string> {
  const r = await call<{ code: string }>('create_invite_link', { b: businessId, label: label.trim() || null, requires_approval: true });
  return r.code;
}

export function revokeInviteLink(id: string): Promise<void> {
  return call('revoke_invite_link', { l: id });
}

/** "ABCD EFGH" is easier to read out over the phone than "ABCDEFGH". */
export const formatCode = (code: string) => `${code.slice(0, 4)} ${code.slice(4)}`;

export interface JoinRequestRow {
  id: string;
  name: string | null;
  phone: string | null;
  message: string | null;
  forBusiness: boolean;
  createdAt: string;
}

export async function listJoinRequests(businessId: string): Promise<JoinRequestRow[]> {
  const { data, error } = await db()
    .from('join_requests')
    .select('id, message, buyer_business_id, created_at, person:profiles!join_requests_user_id_fkey(full_name, phone)')
    .eq('business_id', businessId)
    .eq('status', 'pending')
    .order('created_at');
  if (error) throw new Error('Unable to load join requests.');
  return data.map((r: any) => ({
    id: r.id,
    name: r.person?.full_name ?? null,
    phone: r.person?.phone ?? null,
    message: r.message,
    forBusiness: r.buyer_business_id != null,
    createdAt: r.created_at,
  }));
}

export function reviewJoinRequest(id: string, approve: boolean): Promise<void> {
  return call('review_join_request', { r: id, approve });
}

// --------------------------------------------------------------------------- staff: the team

export interface Member {
  userId: string;
  name: string | null;
  phone: string | null;
  email: string | null;
  roles: StaffRole[];
  title: string | null;
}

export async function listMembers(businessId: string): Promise<Member[]> {
  const { data, error } = await db()
    .from('business_members')
    .select('user_id, roles, title, person:profiles!business_members_user_id_fkey(full_name, phone, email)')
    .eq('business_id', businessId)
    .eq('is_active', true);
  if (error) throw new Error('Unable to load your team.');
  return data
    .map((r: any) => ({
      userId: r.user_id,
      name: r.person?.full_name ?? null,
      phone: r.person?.phone ?? null,
      email: r.person?.email ?? null,
      roles: r.roles as StaffRole[],
      title: r.title,
    }))
    .sort((a, b) => (a.name ?? '').localeCompare(b.name ?? ''));
}

export interface StaffInvite {
  id: string;
  name: string | null;
  phone: string | null;
  email: string | null;
  roles: StaffRole[];
}

export async function listStaffInvites(businessId: string): Promise<StaffInvite[]> {
  const { data, error } = await db()
    .from('invites')
    .select('id, name, phone, email, roles')
    .eq('business_id', businessId)
    .eq('kind', 'staff')
    .eq('status', 'pending')
    .gt('expires_at', new Date().toISOString())
    .order('created_at', { ascending: false });
  if (error) throw new Error('Unable to load invites.');
  return data.map((r) => ({ id: r.id, name: r.name, phone: r.phone, email: r.email, roles: r.roles as StaffRole[] }));
}

export function inviteStaff(businessId: string, phone: string, email: string, name: string, roles: StaffRole[]): Promise<string> {
  return call('invite_staff', { b: businessId, phone: phone.trim() || null, email: email.trim() || null, roles, name: name.trim() || null });
}

export function revokeInvite(id: string): Promise<void> {
  return call('revoke_invite', { inv: id });
}

export function setMemberRoles(businessId: string, userId: string, roles: StaffRole[]): Promise<void> {
  return call('set_member_roles', { b: businessId, member: userId, roles });
}

export function removeMember(businessId: string, userId: string): Promise<void> {
  return call('remove_member', { b: businessId, member: userId });
}
