import { createHash, timingSafeEqual } from "node:crypto";

export function createKlapWebhookSignature(referenceId: string, klapOrderId: string, apiKey: string) {
  return createHash("sha256")
    .update(`${referenceId}${klapOrderId}${apiKey}`)
    .digest("hex");
}

export function isKlapWebhookSignatureValid(
  referenceId: string,
  klapOrderId: string,
  apiKey: string,
  received: string | null,
) {
  if (!received) return false;
  const expectedBuffer = Buffer.from(createKlapWebhookSignature(referenceId, klapOrderId, apiKey), "utf8");
  const actual = Buffer.from(received, "utf8");
  return actual.length === expectedBuffer.length && timingSafeEqual(actual, expectedBuffer);
}
