/**
 * Which business the app is working with right now, readable from plain data functions.
 * AuthProvider keeps these in step with the person's choice (see auth.tsx).
 */

export interface ShopChoice {
  /** The business being shopped at. */
  businessId: string;
  /** Set when buying on behalf of one of the person's own businesses. */
  asBusinessId: string | null;
}

let shop: ShopChoice | null = null;
let workplace: string | null = null;

export function setCurrentShop(s: ShopChoice | null) {
  shop = s;
}

export function setCurrentWorkplace(businessId: string | null) {
  workplace = businessId;
}

export function currentShop(): ShopChoice | null {
  return shop;
}

/** The business a customer screen belongs to. */
export function requireShop(): ShopChoice {
  if (!shop) throw new Error('Choose a shop first.');
  return shop;
}

/** The business a staff screen belongs to. */
export function requireWorkplace(): string {
  if (!workplace) throw new Error('Choose the business you are working for first.');
  return workplace;
}

export function currentWorkplace(): string | null {
  return workplace;
}
