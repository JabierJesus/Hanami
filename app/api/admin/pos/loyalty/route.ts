import { NextResponse } from "next/server";
import { requirePosLocation } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";

async function authorize(request: Request, locationId: string) {
  const access = await requirePosLocation(locationId);
  return access.authorized && access.locationAuthorized;
}

export async function GET(request: Request) {
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const params = new URL(request.url).searchParams;
  const customerId = params.get("customerId") || "";
  const locationId = params.get("locationId") || "";
  if (!customerId || !locationId || !(await authorize(request, locationId))) return NextResponse.json({ error: "No autorizado para este local" }, { status: 403 });
  const { data, error } = await supabaseServer.from("customer_loyalty").select("customer_id,qualifying_count,rewards_available,program_id,loyalty_programs(name,qualifying_purchases,reward_description,reward_product_id,active)").eq("customer_id", customerId).maybeSingle();
  if (error) return NextResponse.json({ error: "No se pudo consultar fidelización" }, { status: 500 });
  return NextResponse.json({ loyalty: data || null }, { headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(request: Request) {
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const customerId = typeof body?.customerId === "string" ? body.customerId : "";
  const locationId = typeof body?.locationId === "string" ? body.locationId : "";
  const idempotencyKey = typeof body?.idempotencyKey === "string" ? body.idempotencyKey : "";
  if (!customerId || !locationId || idempotencyKey.length < 16 || idempotencyKey.length > 120) return NextResponse.json({ error: "Datos de canje inválidos" }, { status: 400 });
  const access = await requirePosLocation(locationId);
  if (!access.authorized || !access.locationAuthorized) return NextResponse.json({ error: "No autorizado para este local" }, { status: 403 });
  const { data, error } = await supabaseServer.rpc("redeem_loyalty_reward", { p_customer_id: customerId, p_idempotency_key: idempotencyKey });
  if (error) return NextResponse.json({ error: "No hay una recompensa disponible" }, { status: 409 });
  return NextResponse.json(data);
}
