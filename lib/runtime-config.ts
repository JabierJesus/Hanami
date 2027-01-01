export type HanamiEnv = "local" | "staging" | "production";
export type KlapEnv = "disabled" | "sandbox" | "production";
export type VercelEnv = "development" | "preview" | "production";

export type RuntimeEnvironment = {
  HANAMI_ENV?: string;
  KLAP_ENV?: string;
  VERCEL_ENV?: string;
  VERCEL_AUTOMATION_BYPASS_SECRET?: string;
  NODE_ENV?: string;
  NEXT_PUBLIC_SUPABASE_URL?: string;
  KLAP_API_KEY?: string;
  KLAP_API_BASE_URL?: string;
  KLAP_WEBHOOK_BASE_URL?: string;
  KLAP_RETURN_BASE_URL?: string;
  NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT?: string;
};

export type HanamiRuntimeConfig = {
  hanamiEnv: HanamiEnv;
  klapEnv: KlapEnv;
  vercelEnv?: VercelEnv;
  nodeEnv?: string;
  supabaseUrl: string;
  klapApiBaseUrl?: string;
  klapWebhookBaseUrl?: string;
  klapReturnBaseUrl?: string;
  sandboxCheckoutEnabled: boolean;
};

export const KLAP_SANDBOX_API_ORIGIN = "https://api-pasarela-sandbox.mcdesaqa.cl";

function fail(message: string): never {
  throw new Error(`Invalid Hanami runtime configuration: ${message}`);
}

function required(value: string | undefined, name: string): string {
  if (!value?.trim()) fail(`${name} is required`);
  return value.trim();
}

function enumValue<T extends string>(value: string | undefined, name: string, allowed: readonly T[]): T {
  const normalized = value?.trim();
  if (!normalized || !allowed.includes(normalized as T)) {
    fail(`${name} must be one of ${allowed.join(", ")}`);
  }
  return normalized as T;
}

function parseUrl(value: string, name: string): URL {
  try {
    return new URL(value);
  } catch {
    fail(`${name} must be a valid URL`);
  }
}

function withoutTrailingSlash(value: string): string {
  return value.replace(/\/$/, "");
}

export function parseRuntimeConfig(env: RuntimeEnvironment): HanamiRuntimeConfig {
  const hanamiEnv = enumValue(env.HANAMI_ENV, "HANAMI_ENV", ["local", "staging", "production"] as const);
  const klapEnv = enumValue(env.KLAP_ENV, "KLAP_ENV", ["disabled", "sandbox", "production"] as const);
  const vercelEnv = env.VERCEL_ENV
    ? enumValue(env.VERCEL_ENV, "VERCEL_ENV", ["development", "preview", "production"] as const)
    : undefined;
  const supabaseUrl = required(env.NEXT_PUBLIC_SUPABASE_URL, "NEXT_PUBLIC_SUPABASE_URL");
  const sandboxCheckoutEnabled = env.NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT === "true";

  if (klapEnv === "production") {
    fail("Klap production is disabled until explicitly authorized and implemented");
  }
  if (hanamiEnv === "production" && klapEnv !== "disabled") {
    fail("HANAMI_ENV=production requires KLAP_ENV=disabled until payment activation is approved");
  }
  if (vercelEnv === "production" && klapEnv !== "disabled") {
    fail("VERCEL_ENV=production requires KLAP_ENV=disabled until payment activation is approved");
  }
  if (hanamiEnv === "staging" && vercelEnv && vercelEnv !== "preview") {
    fail("HANAMI_ENV=staging requires VERCEL_ENV=preview when VERCEL_ENV is set");
  }
  if (hanamiEnv === "local" && vercelEnv && vercelEnv !== "development") {
    fail("HANAMI_ENV=local requires VERCEL_ENV=development when VERCEL_ENV is set");
  }

  const supabase = parseUrl(supabaseUrl, "NEXT_PUBLIC_SUPABASE_URL");
  const isLocalSupabase = supabase.protocol === "http:" &&
    (supabase.hostname === "127.0.0.1" || supabase.hostname === "localhost") &&
    (supabase.port || "80") === "54321";
  if (hanamiEnv === "local" && !isLocalSupabase) {
    fail("HANAMI_ENV=local requires local Supabase at port 54321");
  }
  if (hanamiEnv === "staging" && (supabase.protocol !== "https:" || isLocalSupabase)) {
    fail("HANAMI_ENV=staging requires a hosted HTTPS Supabase project");
  }
  if (sandboxCheckoutEnabled && klapEnv !== "sandbox") {
    fail("NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT=true requires KLAP_ENV=sandbox");
  }

  let klapApiBaseUrl: string | undefined;
  let webhookBaseUrl: string | undefined;
  let returnBaseUrl: string | undefined;
  if (sandboxCheckoutEnabled) {
    klapApiBaseUrl = withoutTrailingSlash(required(env.KLAP_API_BASE_URL, "KLAP_API_BASE_URL"));
    webhookBaseUrl = withoutTrailingSlash(required(env.KLAP_WEBHOOK_BASE_URL, "KLAP_WEBHOOK_BASE_URL"));
    returnBaseUrl = withoutTrailingSlash(required(env.KLAP_RETURN_BASE_URL, "KLAP_RETURN_BASE_URL"));

    const klapApi = parseUrl(klapApiBaseUrl, "KLAP_API_BASE_URL");
    if (klapApi.origin !== KLAP_SANDBOX_API_ORIGIN || klapApi.pathname !== "/") {
      fail("sandbox Klap requests must use the official sandbox origin");
    }

    const webhook = parseUrl(webhookBaseUrl, "KLAP_WEBHOOK_BASE_URL");
    if (webhook.protocol !== "https:" || webhook.username || webhook.password) {
      fail("KLAP_WEBHOOK_BASE_URL must be an HTTPS URL without embedded credentials");
    }

    const returnUrl = parseUrl(returnBaseUrl, "KLAP_RETURN_BASE_URL");
    const localReturn = returnUrl.protocol === "http:" &&
      (returnUrl.hostname === "127.0.0.1" || returnUrl.hostname === "localhost");
    if (returnUrl.protocol !== "https:" && !(hanamiEnv === "local" && localReturn)) {
      fail("KLAP_RETURN_BASE_URL must be HTTPS outside local development");
    }
    required(env.KLAP_API_KEY, "KLAP_API_KEY");
    if (
      hanamiEnv === "staging" &&
      vercelEnv === "preview"
    ) {
      required(
        env.VERCEL_AUTOMATION_BYPASS_SECRET,
        "VERCEL_AUTOMATION_BYPASS_SECRET",
      );
    }
  }

  return {
    hanamiEnv,
    klapEnv,
    vercelEnv,
    nodeEnv: env.NODE_ENV,
    supabaseUrl,
    klapApiBaseUrl,
    klapWebhookBaseUrl: webhookBaseUrl,
    klapReturnBaseUrl: returnBaseUrl,
    sandboxCheckoutEnabled,
  };
}

export function getRuntimeConfig(): HanamiRuntimeConfig {
  return parseRuntimeConfig(process.env);
}
