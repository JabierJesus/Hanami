import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { isKlapWebhookSignatureValid } from "./klap-signature.ts";
import { parseRuntimeConfig } from "./runtime-config.ts";

const env = {
  HANAMI_ENV: "staging",
  KLAP_ENV: "sandbox",
  VERCEL_ENV: "preview",
  VERCEL_AUTOMATION_BYPASS_SECRET: "A".repeat(32),
  NODE_ENV: "production",
  NEXT_PUBLIC_SUPABASE_URL: "https://staging-project.supabase.co",
  KLAP_API_KEY: "synthetic-sandbox-key",
  KLAP_API_BASE_URL: "https://api-pasarela-sandbox.mcdesaqa.cl",
  KLAP_WEBHOOK_BASE_URL: "https://staging.example.test",
  KLAP_RETURN_BASE_URL: "https://staging.example.test",
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "true",
};
assert.equal(parseRuntimeConfig(env).nodeEnv, "production");

const referenceId = "synthetic-reference";
const klapOrderId = "synthetic-klap-order";

// The exact digest is intentionally generated without logging the key.
const signature = createHash("sha256")
  .update(`${referenceId}${klapOrderId}${env.KLAP_API_KEY}`)
  .digest("hex");
assert.equal(isKlapWebhookSignatureValid(referenceId, klapOrderId, env.KLAP_API_KEY, signature), true);
assert.equal(isKlapWebhookSignatureValid(referenceId, klapOrderId, env.KLAP_API_KEY, `${signature}x`), false);
assert.equal(isKlapWebhookSignatureValid(referenceId, klapOrderId, env.KLAP_API_KEY, null), false);
assert.equal(isKlapWebhookSignatureValid(referenceId, klapOrderId, env.KLAP_API_KEY, `${signature}x`), false);

const originalRuntime = { ...process.env };
Object.assign(process.env, {
  HANAMI_ENV: "staging",
  KLAP_ENV: "sandbox",
  VERCEL_ENV: "preview",
  NEXT_PUBLIC_SUPABASE_URL: env.NEXT_PUBLIC_SUPABASE_URL,
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "false",
});
delete process.env.KLAP_API_KEY;
delete process.env.KLAP_API_BASE_URL;
delete process.env.KLAP_WEBHOOK_BASE_URL;
delete process.env.KLAP_RETURN_BASE_URL;
assert.equal(isKlapWebhookSignatureValid(referenceId, klapOrderId, "anything", "anything"), false);
for (const key of Object.keys(process.env)) {
  if (!(key in originalRuntime)) delete process.env[key];
}
Object.assign(process.env, originalRuntime);
console.log("klap signature tests passed");
