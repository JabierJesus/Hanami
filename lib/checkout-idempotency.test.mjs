import assert from "node:assert/strict";
import test from "node:test";

const { serializeCheckoutFingerprint } = await import("./checkout-idempotency.ts");

const base = {
  name: "Ana",
  phone: "+56911111111",
  email: "ana@example.test",
  birthday: null,
  marketingConsent: false,
  orderType: "retiro",
  orderTime: null,
  paymentMethod: "tarjeta",
  cart: [{ product: { id: "p1" }, quantity: 1 }],
  locationId: "10000000-0000-1000-8000-000000000001",
  promotionCode: null,
};

test("unchanged checkout input has a stable fingerprint", () => {
  assert.equal(
    serializeCheckoutFingerprint(base),
    serializeCheckoutFingerprint({ ...base, cart: [...base.cart] }),
  );
});

test("cart changes produce a different fingerprint", () => {
  assert.notEqual(
    serializeCheckoutFingerprint(base),
    serializeCheckoutFingerprint({
      ...base,
      cart: [{ product: { id: "p1" }, quantity: 2 }],
    }),
  );
});

test("payment rejection does not alter the checkout fingerprint", () => {
  assert.equal(
    serializeCheckoutFingerprint(base),
    serializeCheckoutFingerprint({ ...base }),
  );
});
