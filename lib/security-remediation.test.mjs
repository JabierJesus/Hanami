import assert from "node:assert/strict";
import test from "node:test";
import { createPosRequestFingerprint } from "./pos-idempotency.ts";
import { createTrackingToken, hashTrackingToken, trackingTokenMatches } from "./tracking-token.ts";

test("POS fingerprint is stable and changes when transaction contents change", () => {
  const first = createPosRequestFingerprint({ locationId: "a", cart: [{ quantity: 1, product: { id: "p" } }] });
  const reordered = createPosRequestFingerprint({ cart: [{ product: { id: "p" }, quantity: 1 }], locationId: "a" });
  assert.equal(first, reordered);
  assert.notEqual(first, createPosRequestFingerprint({ locationId: "b", cart: [{ quantity: 1, product: { id: "p" } }] }));
});

test("tracking credentials are random, one-way, and reject alteration", () => {
  const issued = createTrackingToken();
  assert.equal(trackingTokenMatches(issued.token, issued.hash), true);
  assert.equal(trackingTokenMatches(`${issued.token}x`, issued.hash), false);
  assert.equal(hashTrackingToken(issued.token), issued.hash);
});
