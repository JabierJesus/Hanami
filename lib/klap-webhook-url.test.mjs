import assert from "node:assert/strict";
import { buildKlapWebhookUrl } from "./klap-webhook-url.ts";

const original = { ...process.env };
const setEnv = (values) => {
  for (const key of Object.keys(process.env)) delete process.env[key];
  for (const [key, value] of Object.entries(values)) {
    if (value !== undefined) process.env[key] = value;
  }
};

const common = {
  HANAMI_ENV: "staging",
  KLAP_ENV: "sandbox",
  VERCEL_ENV: "preview",
  VERCEL_AUTOMATION_BYPASS_SECRET: "A".repeat(32),
  NEXT_PUBLIC_SUPABASE_URL: "https://staging-project.supabase.co",
  KLAP_API_KEY: "synthetic-sandbox-key",
  KLAP_API_BASE_URL: "https://api-pasarela-sandbox.mcdesaqa.cl",
  KLAP_WEBHOOK_BASE_URL: "https://staging.example.test",
  KLAP_RETURN_BASE_URL: "https://staging.example.test",
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "true",
};

setEnv(common);
assert.equal(
  buildKlapWebhookUrl("https://staging.example.test", "confirm", "A".repeat(32)),
  "https://staging.example.test/api/webhooks/klap?event=confirm&x-vercel-protection-bypass=" + "A".repeat(32),
);

assert.throws(() => buildKlapWebhookUrl("https://staging.example.test", "reject", ""));

assert.equal(
  buildKlapWebhookUrl("https://staging.example.test", "validation"),
  "https://staging.example.test/api/webhooks/klap?event=validation",
);

setEnv(original);
console.log("klap webhook URL tests passed");
