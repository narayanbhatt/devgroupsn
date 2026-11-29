import { describe, expect, it, jest } from '@jest/globals';

import { hasRole, readContext } from '@/lib/auth';

jest.mock('@/lib/supabase', () => ({ supabase: null, isSupabaseConfigured: false }));
jest.mock('@react-native-async-storage/async-storage', () => jest.requireActual('@react-native-async-storage/async-storage/jest/async-storage-mock'));


describe('readContext', () => {
  const ctx = {
    platform_admin: false,
    staff_of: [
      { business_id: 'b1', name: 'Sharma Store', status: 'applied' as const, is_owner: true, roles: [] },
      { business_id: 'b2', name: 'Closed Co', status: 'closed' as const, is_owner: false, roles: ['finance' as const] },
    ],
    customer_of: [
      { business_id: 's1', name: 'DEV Group', business_status: 'active' as const, link_status: 'active', unread_chats: 2 },
      { business_id: 's2', name: 'Blocked Shop', business_status: 'active' as const, link_status: 'blocked' },
      { business_id: 's3', name: 'Paused Shop', business_status: 'suspended' as const, link_status: 'active' },
    ],
    buying_for: [
      {
        business_id: 's1',
        name: 'DEV Group',
        business_status: 'active' as const,
        link_status: 'active',
        as_business_id: 'b1',
        as_business_name: 'Sharma Store',
      },
    ],
    invites: [{ id: 'i1', kind: 'customer' as const, expires_at: '2026-12-01', business_id: 's4', business_name: 'Kisan Traders' }],
  };
  const r = readContext(ctx);

  it('keeps businesses the person can still work for, and treats the owner as admin', () => {
    expect(r.workplaces.map((w) => w.businessId)).toEqual(['b1']);
    expect(r.workplaces[0].roles).toEqual(['admin']);
    expect(hasRole(r.workplaces[0].roles, 'catalog_admin')).toBe(true);
  });

  it('lists only shops the person can buy from, for themselves and for their business', () => {
    expect(r.shops.map((s) => s.key)).toEqual(['s1', 's1:b1']);
    expect(r.shops[0].unreadChats).toBe(2);
    expect(r.shops[1].asBusinessName).toBe('Sharma Store');
  });

  it('reads invites and handles missing lists', () => {
    expect(r.invites[0]).toMatchObject({ id: 'i1', businessName: 'Kisan Traders', roles: [] });
    expect(readContext({})).toEqual({ workplaces: [], shops: [], invites: [], joinRequests: [], platformAdmin: false });
  });
});
