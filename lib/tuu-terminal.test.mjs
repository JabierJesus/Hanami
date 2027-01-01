import assert from "node:assert/strict";
import {
  TUU_REMOTE_PAYMENT_CREATE_URL,
  buildTuuRemotePaymentRequest,
  normalizeTuuStatus,
  parseTuuProviderResponse,
  tuuApiHeaders,
  tuuStatusUrl,
} from "./tuu-terminal.ts";

const idempotencyKey = "11111111-1111-4111-8111-111111111111";
const request = buildTuuRemotePaymentRequest({
  idempotencyKey,
  amount: 1500,
  device: "PRO2-SERIAL-1",
  description: "Pedido staging",
  dteType: 0,
  cashbackAmount: 0,
  tipAmount: 0,
  paymentMethod: 3,
});
assert.equal(request.amount, 1500);
assert.equal(TUU_REMOTE_PAYMENT_CREATE_URL, "https://integrations.payment.haulmer.com/RemotePayment/v2/Create");
assert.equal(tuuApiHeaders("server-only-key")["X-API-Key"], "server-only-key");
assert.equal(tuuStatusUrl(idempotencyKey).endsWith(idempotencyKey), true);
assert.equal(normalizeTuuStatus("Completed"), "approved");
assert.equal(normalizeTuuStatus("Failed"), "rejected");
assert.equal(normalizeTuuStatus({ status: "Completed" }), "unknown");
assert.throws(() => buildTuuRemotePaymentRequest({ ...request, amount: 99 }));
assert.throws(() => buildTuuRemotePaymentRequest({ ...request, idempotencyKey: "short" }));
assert.throws(() => parseTuuProviderResponse({ status: "Completed" }), /esquema de respuesta TUU/);

console.log("TUU request contract tests passed");
