import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";
import { renderMarketingTemplate } from "@/lib/marketing";

export async function GET(request: Request, { params }: { params: Promise<{ campaignId: string }> }) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const { campaignId } = await params;
  const { data: campaign, error } = await supabaseServer.from("marketing_campaigns").select("id,brand_id,subject,template_html,template_text").eq("id", campaignId).maybeSingle();
  if (error || !campaign) return NextResponse.json({ error: "Campaña no encontrada" }, { status: 404 });
  const { data: count, error: countError } = await supabaseServer.rpc("preview_marketing_campaign", { p_campaign_id: campaignId });
  if (countError) return NextResponse.json({ error: "No se pudo calcular la audiencia" }, { status: 500 });
  const rendered = renderMarketingTemplate(campaign.template_html, campaign.template_text, { customerName: "Cliente de prueba", couponCode: "HANAMI-DEMO", unsubscribeUrl: "https://example.invalid/marketing/unsubscribe?token=preview" });
  return NextResponse.json({ subject: campaign.subject, html: rendered.html, text: rendered.text, recipientCount: count?.recipientCount ?? 0 }, { headers: { "Cache-Control": "private, no-store" } });
}
