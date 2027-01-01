import assert from "node:assert/strict";
import {
  assertTerminalAssignment,
  canCommitTerminalPayment,
  commitTerminalPayment,
  TerminalAssignmentError,
  TerminalPaymentConflictError,
  normalizeTerminalStatus,
} from "./terminal-payment.ts";
import { MockTerminalProvider } from "./terminal-payment-mock.ts";

const terminal = {
  id: "terminal-1",
  locationId: "location-1",
  provider: "tuu",
  providerTerminalId: "PRO2-SERIAL-1",
  displayName: "TUU Pro 2 Centro",
  active: true,
};
const intent = {
  orderId: "order-1",
  locationId: "location-1",
  terminalId: terminal.id,
  amount: 1500,
  currency: "CLP",
  idempotencyKey: "11111111-1111-4111-8111-111111111111",
};

assert.doesNotThrow(() => assertTerminalAssignment(terminal, intent.locationId));
assert.throws(() => assertTerminalAssignment({ ...terminal, locationId: "other" }, intent.locationId), TerminalAssignmentError);
assert.equal(normalizeTerminalStatus("Completed"), "approved");
assert.equal(normalizeTerminalStatus("Canceled"), "cancelled");
assert.equal(normalizeTerminalStatus("future-status"), "unknown");

const provider = new MockTerminalProvider();
const created = await provider.createPayment(intent, terminal);
assert.equal(created.status, "pending");
assert.equal((await provider.createPayment(intent, terminal)).providerReference, created.providerReference);
await assert.rejects(
  provider.createPayment({ ...intent, amount: 1600 }, terminal),
  TerminalPaymentConflictError,
);
assert.equal((await provider.setProviderStatus(intent.idempotencyKey, "Sent")).status, "sent");
assert.equal((await provider.setProviderStatus(intent.idempotencyKey, "Processing")).status, "processing");
assert.equal((await provider.setProviderStatus(intent.idempotencyKey, "Completed")).status, "approved");

const approved = { ...created, status: "approved" };
assert.equal(canCommitTerminalPayment(approved), true);
const firstCommit = commitTerminalPayment(approved);
assert.equal(firstCommit.committed, true);
assert.equal(firstCommit.payment.status, "committed");
assert.equal(commitTerminalPayment(firstCommit.payment).committed, false);
assert.throws(() => commitTerminalPayment({ ...created, status: "unknown" }), TerminalPaymentConflictError);
await assert.rejects(provider.cancelPayment(approved), TerminalPaymentConflictError);

console.log("terminal payment state tests passed");
