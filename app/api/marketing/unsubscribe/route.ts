import { createHash } from "node:crypto";
import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";

export async function POST(request: Request) {
  const limited = await enforceRateLimit(request, "privacy_request");
  if (limited) return limited;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const token = typeof body?.token === "string" ? body.token.trim() : "";
  if (!/^[a-f0-9]{64}$/i.test(token)) return NextResponse.json({ error: "Enlace de baja inválido o vencido." }, { status: 400 });
  const tokenHash = createHash("sha256").update(token).digest("hex");
  const { data: link, error } = await supabaseServer.from("marketing_unsubscribe_tokens").select("id,customer_id,brand_id,expires_at,used_at,customers(email)").eq("token_hash", tokenHash).maybeSingle();
  if (error || !link || link.used_at || new Date(link.expires_at).getTime() < Date.now()) return NextResponse.json({ error: "Enlace de baja inválido o vencido." }, { status: 410 });
  const { error: consentError } = await supabaseServer.rpc("withdraw_customer_marketing_consent", { p_customer_id: link.customer_id, p_brand_id: link.brand_id, p_source: "email_unsubscribe" });
  if (consentError) return NextResponse.json({ error: "No se pudo procesar la baja." }, { status: 503 });
  const customer = Array.isArray(link.customers) ? link.customers[0] : link.customers as { email?: string | null } | null;
  if (customer?.email) {
    const { error: suppressionError } = await supabaseServer.from("email_suppressions").insert({ email: customer.email.toLowerCase(), brand_id: link.brand_id, reason: "unsubscribe", source_event_id: link.id });
    if (suppressionError && suppressionError.code !== "23505") return NextResponse.json({ error: "No se pudo procesar la baja." }, { status: 503 });
    const [{ error: outboxError }, { error: recipientError }] = await Promise.all([
      supabaseServer.from("email_outbox").update({ status: "suppressed", last_error: "marketing consent withdrawn" }).eq("customer_id", link.customer_id).eq("brand_id", link.brand_id).eq("kind", "marketing").in("status", ["queued", "sending"]),
      supabaseServer.from("marketing_campaign_recipients").update({ status: "suppressed", last_error: "marketing consent withdrawn" }).eq("customer_id", link.customer_id).in("status", ["queued", "sending"]),
    ]);
    if (outboxError || recipientError) return NextResponse.json({ error: "No se pudo procesar la baja." }, { status: 503 });
  }
  await supabaseServer.from("marketing_unsubscribe_tokens").update({ used_at: new Date().toISOString() }).eq("id", link.id);
  return NextResponse.json({ success: true, message: "Se detuvieron las comunicaciones de marketing para esta marca." }, { headers: { "Cache-Control": "no-store" } });
}
