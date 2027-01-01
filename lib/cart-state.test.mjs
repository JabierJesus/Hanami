import assert from "node:assert/strict";
import test from "node:test";
import { clearCartState } from "./cart-state.ts";

test("clearing an empty cart is a no-op", () => {
  const empty = [];
  assert.strictEqual(clearCartState(empty), empty);
});

test("clearing a non-empty cart returns an empty cart", () => {
  assert.deepEqual(clearCartState([{ id: "item" }]), []);
});
