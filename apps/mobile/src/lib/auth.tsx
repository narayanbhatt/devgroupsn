import AsyncStorage from '@react-native-async-storage/async-storage';
import type { Session } from '@supabase/supabase-js';
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';

import * as Linking from 'expo-linking';

import { parseAuthCallback } from '@/lib/auth-link';
import { setCurrentShop, setCurrentWorkplace } from '@/lib/current';
import { isSupabaseConfigured, supabase } from '@/lib/supabase';

export type CustomerType = 'individual' | 'business' | 'government' | 'institution' | 'contractor';
/** What a person may do at a business they work for. Admins (and the owner) may do everything. */
export type StaffRole =
  | 'admin'
  | 'catalog_admin'
  | 'order_manager'
  | 'project_manager'
  | 'finance'
  | 'support_agent'
  | 'purchaser';
export type BusinessStatus = 'applied' | 'needs_info' | 'rejected' | 'active' | 'suspended' | 'closed';
export type Locale = 'en' | 'hi';

export interface Profile {
  id: string;
  full_name: string | null;
  email: string | null;
  phone: string | null;
  customer_type: CustomerType;
  status: 'active' | 'disabled';
  locale: Locale;
}

/** A business the person works for. */
export interface Workplace {
  businessId: string;
  name: string;
  logoPath: string | null;
  brandColor: string | null;
  status: BusinessStatus;
  statusNote: string | null;
  isOwner: boolean;
  roles: StaffRole[];
  unreadChats: number;
  pendingJoinRequests: number;
}

/** A business the person buys from, for themselves or for one of their own businesses. */
export interface Shop {
  key: string;
  businessId: string;
  name: string;
  logoPath: string | null;
  brandColor: string | null;
  asBusinessId: string | null;
  asBusinessName: string | null;
  unreadChats: number;
}

export interface PendingInvite {
  id: string;
  kind: 'customer' | 'staff';
  roles: StaffRole[];
  expiresAt: string;
  businessId: string;
  businessName: string;
  logoPath: string | null;
  invitedByName: string | null;
}

export interface PendingJoinRequest {
  id: string;
  businessId: string;
  businessName: string;
  createdAt: string;
}

interface AuthState {
  /** True until the stored session has been read on launch. */
  initializing: boolean;
  session: Session | null;
  profile: Profile | null;
  platformAdmin: boolean;
  workplaces: Workplace[];
  shops: Shop[];
  invites: PendingInvite[];
  joinRequests: PendingJoinRequest[];
  /** The shop the customer screens show. */
  shop: Shop | null;
  chooseShop: (key: string) => void;
  /** The business the staff screens show. */
  workplace: Workplace | null;
  chooseWorkplace: (businessId: string) => void;
  /** Roles at the current workplace. */
  staffRoles: StaffRole[];
  isStaff: boolean;
  /** Staff can switch between the staff tabs and the customer tabs. */
  staffView: boolean;
  setStaffView: (on: boolean) => void;
  /** Set while a password-reset code has been accepted but no new password chosen. */
  recoveryPending: boolean;
  setRecoveryPending: (on: boolean) => void;
  /** Shown on the sign-in screen after an automatic sign-out (e.g. disabled account). */
  notice: string | null;
  clearNotice: () => void;
  /** Reloads the profile and every business link (after joining, inviting, registering…). */
  refreshProfile: () => Promise<void>;
  signOut: () => Promise<void>;
}

const AuthContext = createContext<AuthState | null>(null);
const CHOICE_KEY = 'current-business.v1';

interface Ctx {
  user?: { id: string; full_name?: string; phone?: string; email?: string; locale?: Locale; status?: string };
  platform_admin?: boolean;
  staff_of?: {
    business_id: string;
    name: string;
    logo_path?: string;
    brand_color?: string;
    status: BusinessStatus;
    status_note?: string;
    is_owner: boolean;
    roles: StaffRole[];
    unread_chats?: number;
    pending_join_requests?: number;
  }[];
  customer_of?: {
    business_id: string;
    name: string;
    logo_path?: string;
    brand_color?: string;
    business_status: BusinessStatus;
    link_status: string;
    unread_chats?: number;
  }[];
  buying_for?: {
    business_id: string;
    name: string;
    logo_path?: string;
    brand_color?: string;
    business_status: BusinessStatus;
    link_status: string;
    as_business_id: string;
    as_business_name: string;
  }[];
  invites?: {
    id: string;
    kind: 'customer' | 'staff';
    roles?: StaffRole[];
    expires_at: string;
    business_id: string;
    business_name: string;
    logo_path?: string;
    invited_by_name?: string;
  }[];
  join_requests?: { id: string; business_id: string; business_name: string; created_at: string }[];
}

/** Turns the one start-up call (my_context) into what the screens use. Exported for tests. */
export function readContext(c: Ctx) {
  const workplaces: Workplace[] = (c.staff_of ?? [])
    .filter((w) => w.status !== 'rejected' && w.status !== 'closed')
    .map((w) => ({
      businessId: w.business_id,
      name: w.name,
      logoPath: w.logo_path ?? null,
      brandColor: w.brand_color ?? null,
      status: w.status,
      statusNote: w.status_note ?? null,
      isOwner: w.is_owner,
      roles: w.is_owner && !w.roles.includes('admin') ? ['admin', ...w.roles] : w.roles,
      unreadChats: w.unread_chats ?? 0,
      pendingJoinRequests: w.pending_join_requests ?? 0,
    }));
  const shops: Shop[] = [
    ...(c.customer_of ?? [])
      .filter((s) => s.link_status === 'active' && s.business_status === 'active')
      .map((s) => ({
        key: s.business_id,
        businessId: s.business_id,
        name: s.name,
        logoPath: s.logo_path ?? null,
        brandColor: s.brand_color ?? null,
        asBusinessId: null,
        asBusinessName: null,
        unreadChats: s.unread_chats ?? 0,
      })),
    ...(c.buying_for ?? [])
      .filter((s) => s.link_status === 'active' && s.business_status === 'active')
      .map((s) => ({
        key: `${s.business_id}:${s.as_business_id}`,
        businessId: s.business_id,
        name: s.name,
        logoPath: s.logo_path ?? null,
        brandColor: s.brand_color ?? null,
        asBusinessId: s.as_business_id,
        asBusinessName: s.as_business_name,
        unreadChats: 0,
      })),
  ];
  const invites: PendingInvite[] = (c.invites ?? []).map((i) => ({
    id: i.id,
    kind: i.kind,
    roles: i.roles ?? [],
    expiresAt: i.expires_at,
    businessId: i.business_id,
    businessName: i.business_name,
    logoPath: i.logo_path ?? null,
    invitedByName: i.invited_by_name ?? null,
  }));
  const joinRequests: PendingJoinRequest[] = (c.join_requests ?? []).map((j) => ({
    id: j.id,
    businessId: j.business_id,
    businessName: j.business_name,
    createdAt: j.created_at,
  }));
  return { workplaces, shops, invites, joinRequests, platformAdmin: c.platform_admin === true };
}

type Links = ReturnType<typeof readContext>;
const NO_LINKS: Links = { workplaces: [], shops: [], invites: [], joinRequests: [], platformAdmin: false };

export function AuthProvider({ children }: { children: ReactNode }) {
  const [initializing, setInitializing] = useState(isSupabaseConfigured);
  const [session, setSession] = useState<Session | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [links, setLinks] = useState<Links>(NO_LINKS);
  const [choice, setChoice] = useState<{ shop: string | null; workplace: string | null }>({ shop: null, workplace: null });
  const [staffView, setStaffView] = useState(true);
  const [recoveryPending, setRecoveryPending] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  useEffect(() => {
    AsyncStorage.getItem(CHOICE_KEY)
      .then((raw) => raw && setChoice(JSON.parse(raw)))
      .catch(() => undefined);
  }, []);

  const loadAccount = useCallback(async (s: Session | null) => {
    if (!supabase || !s) {
      setProfile(null);
      setLinks(NO_LINKS);
      return;
    }
    const [{ data: p }, { data: ctx }] = await Promise.all([
      supabase.from('profiles').select('id, full_name, email, phone, customer_type, status, locale').eq('id', s.user.id).maybeSingle(),
      supabase.rpc('my_context'),
    ]);
    if (p?.status === 'disabled') {
      setNotice('This account has been disabled. Please contact the business, or Digitell support.');
      await supabase.auth.signOut();
      return;
    }
    setProfile((p as Profile | null) ?? null);
    setLinks(ctx ? readContext(ctx as Ctx) : NO_LINKS);
  }, []);

  useEffect(() => {
    if (!supabase) return;
    let active = true;
    supabase.auth.getSession().then(async ({ data }) => {
      if (!active) return;
      setSession(data.session);
      await loadAccount(data.session);
      if (active) setInitializing(false);
    });
    const { data: sub } = supabase.auth.onAuthStateChange((event, s) => {
      setSession(s);
      if (event === 'SIGNED_IN' || event === 'SIGNED_OUT' || event === 'USER_UPDATED') {
        // Defer: Supabase recommends not awaiting other client calls inside this callback.
        setTimeout(() => void loadAccount(s), 0);
      }
    });
    return () => {
      active = false;
      sub.subscription.unsubscribe();
    };
  }, [loadAccount]);

  // Links in sign-up and reset emails open the app with a session in them (see auth-link.ts).
  useEffect(() => {
    if (!supabase) return;
    const handle = async (url: string | null) => {
      const r = parseAuthCallback(url);
      if (!r) return;
      if (r.kind === 'error') return setNotice(r.message);
      // A reset link signs the person in, but they must choose a new password first.
      if (r.type === 'recovery') setRecoveryPending(true);
      const { error } = await supabase!.auth.setSession({ access_token: r.accessToken, refresh_token: r.refreshToken });
      if (error) {
        setRecoveryPending(false);
        setNotice('That link has expired or was already used. Sign in, or ask for a new email.');
      }
    };
    Linking.getInitialURL().then(handle);
    const sub = Linking.addEventListener('url', ({ url }) => void handle(url));
    return () => sub.remove();
  }, []);

  // The remembered choice, or the first one when it no longer exists.
  const shop = links.shops.find((x) => x.key === choice.shop) ?? links.shops[0] ?? null;
  const workplace = links.workplaces.find((x) => x.businessId === choice.workplace) ?? links.workplaces[0] ?? null;
  // Data functions read these directly, so set them before any child renders.
  setCurrentShop(shop ? { businessId: shop.businessId, asBusinessId: shop.asBusinessId } : null);
  setCurrentWorkplace(workplace?.businessId ?? null);

  const remember = useCallback((next: { shop: string | null; workplace: string | null }) => {
    setChoice(next);
    AsyncStorage.setItem(CHOICE_KEY, JSON.stringify(next)).catch(() => undefined);
  }, []);

  const value = useMemo<AuthState>(
    () => ({
      initializing,
      session,
      profile,
      ...links,
      shop,
      chooseShop: (key) => remember({ shop: key, workplace: choice.workplace }),
      workplace,
      chooseWorkplace: (id) => remember({ shop: choice.shop, workplace: id }),
      staffRoles: workplace?.roles ?? [],
      isStaff: links.workplaces.length > 0,
      staffView,
      setStaffView,
      recoveryPending,
      setRecoveryPending,
      notice,
      clearNotice: () => setNotice(null),
      refreshProfile: () => loadAccount(session),
      signOut: async () => {
        setRecoveryPending(false);
        await supabase?.auth.signOut();
      },
    }),
    [initializing, session, profile, links, shop, workplace, choice, remember, staffView, recoveryPending, notice, loadAccount],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider');
  return ctx;
}

/** Whether a staff member holds a role (admins, including the owner, hold every role). */
export function hasRole(roles: StaffRole[], role: StaffRole) {
  return roles.includes('admin') || roles.includes(role);
}

export const ROLE_LABEL: Record<StaffRole, string> = {
  admin: 'Admin',
  catalog_admin: 'Catalogue',
  order_manager: 'Orders',
  project_manager: 'Projects',
  finance: 'Finance',
  support_agent: 'Support',
  purchaser: 'Buying',
};
