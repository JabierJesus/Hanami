import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { consumeRateLimit, correlationId, limiterUnavailableResponse, rateLimitedResponse } from "@/lib/rate-limit";
import { structuredLog } from "@/lib/observability";

export async function GET(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  try {
    const limit = await consumeRateLimit(request, "admin_sensitive");
    if (limit && !limit.allowed) return rateLimitedResponse(limit);
  } catch {
    return limiterUnavailableResponse();
  }
  const { data, error } = await supabaseServer
    .from("payment_reconciliation_cases")
    .select("id,payment_id,order_id,case_type,status,priority,reason,attempt_count,next_attempt_at,last_attempt_at,created_at,updated_at,resolution_code,resolution_note,resolved_at,payments(amount,status,provider_reference),orders(order_number,payment_status,status),payment_reconciliation_audit(action,actor,note,created_at)")
    .order("created_at", { ascending: false })
    .limit(200);
  if (error) return NextResponse.json({ error: "No se pudo cargar la reconciliación" }, { status: 500 });
  return NextResponse.json(data ?? []);
}

export async function PATCH(request: Request) {
  const { authorized, userId } = await requireAdmin();
  if (!authorized || !userId) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  try {
    const limit = await consumeRateLimit(request, "admin_sensitive");
    if (limit && !limit.allowed) return rateLimitedResponse(limit);
  } catch {
    return limiterUnavailableResponse();
  }
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const caseId = typeof body?.caseId === "string" ? body.caseId : "";
  const status = body?.status === "resolved" || body?.status === "escalated" ? body.status : "";
  const resolutionCode = typeof body?.resolutionCode === "string" ? body.resolutionCode.trim() : "";
  const note = typeof body?.note === "string" ? body.note.trim() : "";
  if (!caseId || !status || !resolutionCode || !note || note.length > 2000) {
    return NextResponse.json({ error: "La resolución requiere estado, código y nota" }, { status: 400 });
  }
  const { data, error } = await supabaseServer.rpc("resolve_payment_reconciliation", {
    p_case_id: caseId,
    p_status: status,
    p_resolution_code: resolutionCode,
    p_note: note,
    p_actor: userId,
  });
  if (error) return NextResponse.json({ error: "No se pudo resolver la incidencia" }, { status: 409 });
  structuredLog("admin_reconciliation_resolution", { requestId: correlationId(request), caseId, status, actor: userId });
  return NextResponse.json(data);
}
