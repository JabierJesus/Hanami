import { createHmac, randomUUID } from "node:crypto";
import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";

export type RateLimitScope =
  | "checkout"
  | "public_order_tracking"
  | "promotion_apply"
  | "admin_login"
  | "admin_sensitive"
  | "privacy_request"
  | "wholesale_inquiry"
  | "webhook_invalid";

type RateLimitOptions = {
  limit: number;
  windowSeconds: number;
  failClosed?: boolean;
};

type RateLimitResult = {
  allowed: boolean;
  retryAfterSeconds: number;
};

const defaults: Record<RateLimitScope, RateLimitOptions> = {
  checkout: { limit: 8, windowSeconds: 300, failClosed: true },
  public_order_tracking: { limit: 60, windowSeconds: 300, failClosed: true },
  promotion_apply: { limit: 30, windowSeconds: 300, failClosed: true },
  admin_login: { limit: 10, windowSeconds: 300, failClosed: true },
  admin_sensitive: { limit: 60, windowSeconds: 60, failClosed: true },
  privacy_request: { limit: 5, windowSeconds: 900, failClosed: true },
  wholesale_inquiry: { limit: 3, windowSeconds: 900, failClosed: true },
  webhook_invalid: { limit: 30, windowSeconds: 300, failClosed: true },
};

function enabled() {
  return process.env.HANAMI_RATE_LIMITING_ENABLED !== "false";
}

function configured(scope: RateLimitScope): RateLimitOptions {
  const prefix = `HANAMI_RATE_LIMIT_${scope.toUpperCase()}`;
  const limit = Number.parseInt(process.env[`${prefix}_LIMIT`] ?? "", 10);
  const windowSeconds = Number.parseInt(process.env[`${prefix}_WINDOW_SECONDS`] ?? "", 10);
  return {
    limit: Number.isInteger(limit) && limit > 0 ? limit : defaults[scope].limit,
    windowSeconds: Number.isInteger(windowSeconds) && windowSeconds > 0
      ? windowSeconds
      : defaults[scope].windowSeconds,
    failClosed: defaults[scope].failClosed,
  };
}

function subjectHash(request: Request, scope: RateLimitScope) {
  const secret = process.env.SUPABASE_SECRET_KEY;
  if (!secret) throw new Error("rate limiting requires a server-only hash secret");

  // Only accept the platform forwarding header when Vercel identifies the
  // runtime. On other runtimes, do not trust client-supplied IP headers.
  const forwarded = process.env.VERCEL === "1"
    ? request.headers.get("x-forwarded-for")?.split(",")[0]?.trim()
    : undefined;
  const userAgent = request.headers.get("user-agent")?.slice(0, 200) ?? "unknown";
  const material = `${scope}|${forwarded ?? "no-platform-ip"}|${userAgent}`;
  return createHmac("sha256", secret).update(material).digest("hex");
}

export async function consumeRateLimit(
  request: Request,
  scope: RateLimitScope,
  override?: Partial<RateLimitOptions>,
): Promise<RateLimitResult | null> {
  if (!enabled()) return null;
  const options = { ...configured(scope), ...override };
  const { data, error } = await supabaseServer.rpc("consume_rate_limit", {
    p_scope: scope,
    p_subject_hash: subjectHash(request, scope),
    p_limit: options.limit,
    p_window_seconds: options.windowSeconds,
  });
  if (error || !data?.[0]) {
    if (options.failClosed) throw new Error("rate limiter unavailable");
    return null;
  }
  return {
    allowed: data[0].allowed === true,
    retryAfterSeconds: Math.max(1, Number(data[0].retry_after_seconds) || options.windowSeconds),
  };
}

export function rateLimitedResponse(result: RateLimitResult) {
  return NextResponse.json(
    { error: "Demasiadas solicitudes. Intenta nuevamente más tarde." },
    { status: 429, headers: { "Retry-After": String(result.retryAfterSeconds) } },
  );
}

export function limiterUnavailableResponse() {
  return NextResponse.json(
    { error: "El servicio no está disponible temporalmente." },
    { status: 503, headers: { "Retry-After": "30" } },
  );
}

export async function enforceRateLimit(
  request: Request,
  scope: RateLimitScope,
): Promise<NextResponse | null> {
  try {
    const result = await consumeRateLimit(request, scope);
    return result && !result.allowed ? rateLimitedResponse(result) : null;
  } catch {
    return limiterUnavailableResponse();
  }
}

export function correlationId(request: Request) {
  const supplied = request.headers.get("x-request-id")?.trim();
  return supplied && /^[A-Za-z0-9._:-]{1,100}$/.test(supplied) ? supplied : randomUUID();
}
