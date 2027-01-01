"use client";

const STORAGE_KEY = "hanami.checkout.idempotency.v1";

export type CheckoutIdempotencyInput = {
  name: string;
  phone: string | null;
  email: string;
  birthday: string | null;
  marketingConsent: boolean;
  orderType: string;
  orderTime: string | null;
  paymentMethod: string;
  cart: unknown[];
  locationId: string;
  promotionCode: string | null;
};

type StoredCheckoutKey = {
  key: string;
  fingerprint: string;
};

export function serializeCheckoutFingerprint(input: CheckoutIdempotencyInput): string {
  return JSON.stringify(input);
}

export function getCheckoutIdempotencyKey(fingerprint: string): string {
  const existing = window.sessionStorage.getItem(STORAGE_KEY);

  if (existing) {
    try {
      const stored = JSON.parse(existing) as Partial<StoredCheckoutKey>;
      if (stored.key && stored.fingerprint === fingerprint) {
        return stored.key;
      }
    } catch {
      // Legacy raw keys are intentionally not reused: their request shape is
      // unknown, so reusing them could bind a changed checkout to an old order.
    }
  }

  const key = crypto.randomUUID();
  window.sessionStorage.setItem(
    STORAGE_KEY,
    JSON.stringify({ key, fingerprint } satisfies StoredCheckoutKey),
  );
  return key;
}

export function clearCheckoutIdempotencyKey(): void {
  window.sessionStorage.removeItem(STORAGE_KEY);
}
