import assert from "node:assert/strict";
import { parseRuntimeConfig } from "./runtime-config.ts";

const base = {
  HANAMI_ENV: "staging",
  KLAP_ENV: "sandbox",
  VERCEL_ENV: "preview",
  NODE_ENV: "production",
  NEXT_PUBLIC_SUPABASE_URL: "https://staging-project.supabase.co",
  KLAP_API_KEY: "synthetic-sandbox-key",
  KLAP_API_BASE_URL: "https://api-pasarela-sandbox.mcdesaqa.cl",
  KLAP_WEBHOOK_BASE_URL: "https://staging.example.test",
  KLAP_RETURN_BASE_URL: "https://staging.example.test",
  VERCEL_AUTOMATION_BYPASS_SECRET: "A".repeat(32),
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "true",
};

assert.equal(parseRuntimeConfig(base).hanamiEnv, "staging");
assert.equal(parseRuntimeConfig(base).nodeEnv, "production");
assert.equal(parseRuntimeConfig({
  HANAMI_ENV: "staging",
  KLAP_ENV: "sandbox",
  VERCEL_ENV: "preview",
  NEXT_PUBLIC_SUPABASE_URL: base.NEXT_PUBLIC_SUPABASE_URL,
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "false",
}).sandboxCheckoutEnabled, false);

assert.equal(parseRuntimeConfig({
  HANAMI_ENV: "production",
  KLAP_ENV: "disabled",
  VERCEL_ENV: "production",
  NEXT_PUBLIC_SUPABASE_URL: "https://production-project.supabase.co",
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "false",
}).klapEnv, "disabled");

assert.doesNotThrow(() => parseRuntimeConfig({
  ...base,
  HANAMI_ENV: "local",
  VERCEL_ENV: undefined,
  NEXT_PUBLIC_SUPABASE_URL: "http://127.0.0.1:54321",
  KLAP_RETURN_BASE_URL: "http://127.0.0.1:3000",
}));

for (const invalid of [
  { ...base, KLAP_API_BASE_URL: "https://api.klap.cl" },
  { ...base, HANAMI_ENV: "production" },
  { ...base, KLAP_ENV: "production" },
  { ...base, HANAMI_ENV: "staging", VERCEL_ENV: "production" },
  { ...base, KLAP_RETURN_BASE_URL: "http://staging.example.test" },
  { ...base, KLAP_API_KEY: "" },
]) {
  assert.throws(() => parseRuntimeConfig(invalid));
}

assert.throws(() => parseRuntimeConfig({
  HANAMI_ENV: "production",
  KLAP_ENV: "disabled",
  VERCEL_ENV: "production",
  NEXT_PUBLIC_SUPABASE_URL: "https://production-project.supabase.co",
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "true",
}));

assert.throws(() => parseRuntimeConfig({
  ...base,
  KLAP_API_KEY: undefined,
}));
assert.throws(() => parseRuntimeConfig({
  ...base,
  VERCEL_AUTOMATION_BYPASS_SECRET: undefined,
}));
assert.throws(() => parseRuntimeConfig({
  ...base,
  NEXT_PUBLIC_SUPABASE_URL: undefined,
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT: "false",
}));

console.log("runtime-config tests passed");
