import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";

const triggerTypes = ["birthday", "first_purchase", "inactivity", "vip_spend", "loyalty_milestone"] as const;

export async function GET(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const { data, error } = await supabaseServer.from("crm_automation_rules").select("id,brand_id,name,trigger_type,campaign_id,config,active,created_at,updated_at,marketing_campaigns(name,subject)").order("created_at", { ascending: false });
  if (error) return NextResponse.json({ error: "No se pudieron cargar las automatizaciones" }, { status: 500 });
  return NextResponse.json({ rules: data || [] }, { headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(request: Request) {
  const access = await requireAdmin();
  if (!access.authorized || !access.userId) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const brandId = body?.brandId === "hanami" || body?.brandId === "mirador" ? body.brandId : null;
  const name = typeof body?.name === "string" ? body.name.trim() : "";
  const triggerType = typeof body?.triggerType === "string" && triggerTypes.includes(body.triggerType as typeof triggerTypes[number]) ? body.triggerType : null;
  const campaignId = typeof body?.campaignId === "string" ? body.campaignId : "";
  const config = body?.config && typeof body.config === "object" && !Array.isArray(body.config) ? body.config : {};
  if (!brandId || !name || !triggerType || !campaignId) return NextResponse.json({ error: "Marca, nombre, disparador y campaña son obligatorios" }, { status: 400 });
  const { data: campaign, error: campaignError } = await supabaseServer.from("marketing_campaigns").select("id,brand_id").eq("id", campaignId).maybeSingle();
  if (campaignError || !campaign || campaign.brand_id !== brandId) return NextResponse.json({ error: "La campaÃ±a no pertenece a la marca seleccionada" }, { status: 400 });
  const typedConfig = config as Record<string, unknown>;
  if (triggerType === "inactivity" && (!Number.isInteger(Number(typedConfig.days)) || Number(typedConfig.days) < 1 || Number(typedConfig.days) > 3650)) return NextResponse.json({ error: "Los dÃ­as de inactividad no son vÃ¡lidos" }, { status: 400 });
  if (triggerType === "vip_spend" && (!Number.isInteger(Number(typedConfig.minimumSpend)) || Number(typedConfig.minimumSpend) < 1)) return NextResponse.json({ error: "El umbral VIP no es vÃ¡lido" }, { status: 400 });
  const { data, error } = await supabaseServer.from("crm_automation_rules").insert({ brand_id: brandId, name, trigger_type: triggerType, campaign_id: campaignId, config, active: body?.active === true, created_by: access.userId }).select("id,brand_id,name,trigger_type,campaign_id,config,active,created_at,updated_at").single();
  if (error) return NextResponse.json({ error: "No se pudo crear la automatización" }, { status: 400 });
  return NextResponse.json({ rule: data }, { status: 201 });
}

export async function PATCH(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const id = typeof body?.id === "string" ? body.id : "";
  if (!id || typeof body?.active !== "boolean") return NextResponse.json({ error: "Datos de automatización inválidos" }, { status: 400 });
  const { data, error } = await supabaseServer.from("crm_automation_rules").update({ active: body.active, updated_at: new Date().toISOString() }).eq("id", id).select("id,active,updated_at").single();
  if (error) return NextResponse.json({ error: "No se pudo actualizar la automatización" }, { status: 500 });
  return NextResponse.json({ rule: data });
}
