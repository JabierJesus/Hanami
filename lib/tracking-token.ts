import { createHash, randomBytes, timingSafeEqual } from "node:crypto";

export function createTrackingToken() {
  const token = randomBytes(32).toString("base64url");
  return { token, hash: hashTrackingToken(token) };
}

export function hashTrackingToken(token: string) {
  return createHash("sha256").update(token).digest("hex");
}

export function trackingTokenMatches(token: string, expectedHash: string) {
  const actual = Buffer.from(hashTrackingToken(token), "hex");
  const expected = Buffer.from(expectedHash, "hex");
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}
