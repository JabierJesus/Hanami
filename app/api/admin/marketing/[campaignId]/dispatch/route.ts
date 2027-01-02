import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";
import { dispatchOutboxBatch, } from "@/lib/email-outbox";
import { marketingSender, publicBrandBaseUrl } from "@/lib/marketing";

export async function POST(request: Request, { params }: { params: Promise<{ campaignId: string }> }) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  if (process.env.HANAMI_MARKETING_SENDING_ENABLED !== "true") return NextResponse.json({ error: "El envío de marketing está desactivado por configuración." }, { status: 503 });
  const { campaignId } = await params;
  const { data: campaign, error } = await supabaseServer.from("marketing_campaigns").select("id,brand_id,status").eq("id", campaignId).maybeSingle();
  if (error || !campaign) return NextResponse.json({ error: "Campaña no encontrada" }, { status: 404 });
  if (!marketingSender(campaign.brand_id)) return NextResponse.json({ error: "Falta el remitente de la marca." }, { status: 503 });
  const { data: queued, error: queueError } = await supabaseServer.rpc("enqueue_marketing_campaign", { p_campaign_id: campaignId, p_public_base_url: publicBrandBaseUrl(campaign.brand_id, request) });
  if (queueError) { console.error("Marketing enqueue failed", { code: queueError.code }); return NextResponse.json({ error: "No se pudo preparar la audiencia." }, { status: 400 }); }
  const delivery = await dispatchOutboxBatch(50, { marketingEnabled: true });
  return NextResponse.json({ queued, delivery }, { headers: { "Cache-Control": "no-store" } });
}
