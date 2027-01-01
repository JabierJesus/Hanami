import { NextResponse } from "next/server";
import { consumeRateLimit, correlationId, limiterUnavailableResponse, rateLimitedResponse } from "@/lib/rate-limit";
import { structuredLog } from "@/lib/observability";

export async function POST(request: Request) {
  try {
    const requestId = correlationId(request);
    const limit = await consumeRateLimit(request, "admin_login");
    if (limit && !limit.allowed) return rateLimitedResponse(limit);
    structuredLog("admin_login_attempt_gate_passed", { requestId });
    return NextResponse.json({ allowed: true });
  } catch {
    return limiterUnavailableResponse();
  }
}
