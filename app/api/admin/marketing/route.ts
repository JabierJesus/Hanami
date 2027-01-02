import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";
import { validateCampaignInput } from "@/lib/marketing";

function safeCampaign(row: Record<string, unknown>) {
  return {
    id: row.id,
    brandId: row.brand_id,
    name: row.name,
    subject: row.subject,
    templateKey: row.template_key,
    segment: row.segment,
    couponConfig: row.coupon_config,
    status: row.status,
    scheduledAt: row.scheduled_at,
    maxRecipients: row.max_recipients,
    recipientCount: row.recipient_count,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

export async function GET(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const { data, error } = await supabaseServer.from("marketing_campaigns").select("id,brand_id,name,subject,template_key,segment,coupon_config,status,scheduled_at,max_recipients,recipient_count,created_at,updated_at").order("created_at", { ascending: false }).limit(100);
  if (error) return NextResponse.json({ error: "No se pudieron cargar las campañas" }, { status: 500 });
  const campaigns = data || [];
  const ids = campaigns.map((campaign) => campaign.id);
  const [{ data: events }, { data: couponIssuances }] = ids.length
    ? await Promise.all([
      supabaseServer.from("email_events").select("campaign_id,event_type").in("campaign_id", ids),
      supabaseServer.from("campaign_coupon_issuances").select("campaign_id,status").in("campaign_id", ids),
    ])
    : [{ data: [] }, { data: [] }];
  const metrics = Object.fromEntries(ids.map((id) => [id, { delivered: 0, bounced: 0, complained: 0, clicked: 0, opened: 0, couponRedeemed: 0 }]));
  for (const event of events || []) {
    if (event.campaign_id && metrics[event.campaign_id] && event.event_type in metrics[event.campaign_id]) metrics[event.campaign_id][event.event_type as keyof typeof metrics[string]] += 1;
  }
  for (const issuance of couponIssuances || []) {
    if (issuance.status === "redeemed" && issuance.campaign_id && metrics[issuance.campaign_id]) metrics[issuance.campaign_id].couponRedeemed += 1;
  }
  return NextResponse.json({ campaigns: campaigns.map((campaign) => ({ ...safeCampaign(campaign), metrics: metrics[campaign.id] })), templateKeys: ["birthday_coupon", "welcome_coupon", "winback", "loyalty_reward", "new_product", "promotional_newsletter"] }, { headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(request: Request) {
  const access = await requireAdmin();
  if (!access.authorized || !access.userId) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const body = await request.json().catch(() => null);
  const parsed = validateCampaignInput(body);
  if (!parsed.ok) return NextResponse.json({ error: parsed.error }, { status: 400 });
  const campaign = parsed.value;
  const { data, error } = await supabaseServer.from("marketing_campaigns").insert({ brand_id: campaign.brandId, name: campaign.name, subject: campaign.subject, template_key: campaign.templateKey, template_html: campaign.templateHtml, template_text: campaign.templateText, segment: campaign.segment, coupon_config: campaign.couponConfig, status: campaign.status, scheduled_at: campaign.scheduledAt, max_recipients: campaign.maxRecipients, created_by: access.userId }).select("id,brand_id,name,subject,template_key,segment,coupon_config,status,scheduled_at,max_recipients,recipient_count,created_at,updated_at").single();
  if (error) { console.error("Marketing campaign creation failed", { code: error.code }); return NextResponse.json({ error: "No se pudo crear la campaña" }, { status: 500 }); }
  return NextResponse.json({ campaign: safeCampaign(data) }, { status: 201 });
}

export async function PATCH(request: Request) {
  const access = await requireAdmin();
  if (!access.authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const id = typeof body?.id === "string" ? body.id : "";
  if (!id) return NextResponse.json({ error: "Falta la campaña" }, { status: 400 });
  const { data: existing, error: lookupError } = await supabaseServer.from("marketing_campaigns").select("*").eq("id", id).maybeSingle();
  if (lookupError || !existing) return NextResponse.json({ error: "Campaña no encontrada" }, { status: 404 });
  if (body?.status === "cancelled") {
    if (!["draft", "scheduled", "sending"].includes(existing.status)) return NextResponse.json({ error: "Esta campaña ya no se puede cancelar" }, { status: 409 });
    const { error: cancelError } = await supabaseServer.from("marketing_campaigns").update({ status: "cancelled", updated_at: new Date().toISOString(), completed_at: new Date().toISOString() }).eq("id", id).in("status", ["draft", "scheduled", "sending"]);
    if (cancelError) return NextResponse.json({ error: "No se pudo cancelar la campaña" }, { status: 500 });
    const [outboxResult, recipientResult] = await Promise.all([
      supabaseServer.from("email_outbox").update({ status: "suppressed", last_error: "campaign cancelled" }).eq("campaign_id", id).in("status", ["queued", "sending"]),
      supabaseServer.from("marketing_campaign_recipients").update({ status: "cancelled", last_error: "campaign cancelled" }).eq("campaign_id", id).in("status", ["queued", "sending"]),
    ]);
    if (outboxResult.error || recipientResult.error) return NextResponse.json({ error: "No se pudo cancelar la cola de la campaña" }, { status: 503 });
    return NextResponse.json({ cancelled: true, id });
  }
  if (!["draft", "scheduled"].includes(existing.status)) return NextResponse.json({ error: "Solo se pueden editar campañas en borrador o programadas" }, { status: 409 });
  const merged = { brandId: body?.brandId ?? existing.brand_id, name: body?.name ?? existing.name, subject: body?.subject ?? existing.subject, templateKey: body?.templateKey ?? existing.template_key, templateHtml: body?.templateHtml ?? existing.template_html, templateText: body?.templateText ?? existing.template_text, segment: body?.segment ?? existing.segment, couponConfig: body?.couponConfig === undefined ? existing.coupon_config : body.couponConfig, scheduledAt: body?.scheduledAt === undefined ? existing.scheduled_at : body.scheduledAt, maxRecipients: body?.maxRecipients ?? existing.max_recipients };
  const parsed = validateCampaignInput(merged);
  if (!parsed.ok) return NextResponse.json({ error: parsed.error }, { status: 400 });
  const campaign = parsed.value;
  const { data, error } = await supabaseServer.from("marketing_campaigns").update({ brand_id: campaign.brandId, name: campaign.name, subject: campaign.subject, template_key: campaign.templateKey, template_html: campaign.templateHtml, template_text: campaign.templateText, segment: campaign.segment, coupon_config: campaign.couponConfig, status: campaign.status, scheduled_at: campaign.scheduledAt, max_recipients: campaign.maxRecipients, updated_at: new Date().toISOString() }).eq("id", id).select("id,brand_id,name,subject,template_key,segment,coupon_config,status,scheduled_at,max_recipients,recipient_count,created_at,updated_at").single();
  if (error) return NextResponse.json({ error: "No se pudo actualizar la campaña" }, { status: 500 });
  return NextResponse.json({ campaign: safeCampaign(data) });
}
