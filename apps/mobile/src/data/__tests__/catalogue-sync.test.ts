import { describe, expect, it, jest } from '@jest/globals';

import { mergeSync } from '@/data/catalogue';

jest.mock('@/lib/supabase', () => ({ supabase: null, isSupabaseConfigured: false }));
jest.mock('@react-native-async-storage/async-storage', () => jest.requireActual('@react-native-async-storage/async-storage/jest/async-storage-mock'));


const product = (id: string, name: string, status = 'published') => ({
  id,
  sku: id.toUpperCase(),
  category_id: 'c1',
  name,
  pricing_type: 'fixed' as const,
  listed_price: '100',
  tax_rate: 18,
  unit: 'piece',
  status: status as 'published',
  images: ['https://example.com/a.jpg'],
});
const sync = (over: object) => ({
  server_time: '2026-11-29T10:00:00Z',
  locale: 'hi',
  categories: [],
  products: [],
  removed_product_ids: [],
  removed_category_ids: [],
  ...over,
});

describe('mergeSync', () => {
  const first = mergeSync(
    null,
    sync({
      categories: [{ id: 'c1', slug: 'light', name: 'लाइट', sort_order: 1, is_active: true }],
      products: [product('p1', 'स्ट्रीट लाइट'), product('p2', 'बेंच')],
    }),
  );

  it('builds the first copy, sorted by name, with prices as numbers', () => {
    expect(first.products.map((p) => p.id)).toEqual(['p2', 'p1']);
    expect(first.products[0].listedPrice).toBe(100);
    expect(first.products[0].images[0].url).toBe('https://example.com/a.jpg');
    expect(first.serverTime).toBe('2026-11-29T10:00:00Z');
  });

  it('applies only the changes on the next sync', () => {
    const next = mergeSync(
      first,
      sync({ server_time: '2026-11-29T11:00:00Z', products: [product('p3', 'सोलर')], removed_product_ids: ['p2'] }),
    );
    expect(next.products.map((p) => p.id).sort()).toEqual(['p1', 'p3']);
    expect(next.categories).toHaveLength(1);
  });

  it('starts again when the language changes', () => {
    const en = mergeSync(first, sync({ locale: 'en', products: [product('p1', 'Street light')] }));
    expect(en.products.map((p) => p.name)).toEqual(['Street light']);
  });
});
