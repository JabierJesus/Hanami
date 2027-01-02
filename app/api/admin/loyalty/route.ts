import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";

export async function GET(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const [program, states] = await Promise.all([
    supabaseServer.from("loyalty_programs").select("id,name,qualifying_purchases,qualifying_amount,reward_description,reward_product_id,active,updated_at").order("updated_at", { ascending: false }).limit(1).maybeSingle(),
    supabaseServer.from("customer_loyalty").select("customer_id,program_id,qualifying_count,rewards_available,updated_at,customers(name,phone)").order("updated_at", { ascending: false }).limit(200),
  ]);
  if (program.error || states.error) return NextResponse.json({ error: "No se pudo cargar fidelización" }, { status: 500 });
  return NextResponse.json({ program: program.data, customers: states.data || [] }, { headers: { "Cache-Control": "private, no-store" } });
}

export async function PATCH(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const qualifyingPurchases = Number(body?.qualifyingPurchases);
  const qualifyingAmount = body?.qualifyingAmount === undefined || body?.qualifyingAmount === "" ? 0 : Number(body.qualifyingAmount);
  const name = typeof body?.name === "string" ? body.name.trim() : "";
  const rewardDescription = typeof body?.rewardDescription === "string" ? body.rewardDescription.trim() : "";
  const rewardProductId = body?.rewardProductId === null || body?.rewardProductId === undefined || body?.rewardProductId === "" ? null : typeof body.rewardProductId === "string" ? body.rewardProductId.trim() : null;
  if (!Number.isInteger(qualifyingPurchases) || qualifyingPurchases < 1 || !Number.isInteger(qualifyingAmount) || qualifyingAmount < 0 || !name || !rewardDescription) return NextResponse.json({ error: "Configura nombre, compras requeridas, monto mínimo y recompensa" }, { status: 400 });
  const { data, error } = await supabaseServer.from("loyalty_programs").upsert({ id: typeof body?.id === "string" ? body.id : undefined, name, qualifying_purchases: qualifyingPurchases, qualifying_amount: qualifyingAmount, reward_description: rewardDescription, reward_product_id: rewardProductId, active: body?.active === true, updated_at: new Date().toISOString() }).select().single();
  if (error) return NextResponse.json({ error: "No se pudo guardar el programa" }, { status: 500 });
  return NextResponse.json(data);
}

export async function POST(request: Request) {
  const { authorized } = await requireAdmin();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const key = request.headers.get("Idempotency-Key")?.trim() || "";
  if (key.length < 16 || key.length > 120) return NextResponse.json({ error: "Falta una clave de operación válida" }, { status: 400 });
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const customerId = typeof body?.customerId === "string" ? body.customerId : "";
  if (!customerId) return NextResponse.json({ error: "Falta el cliente" }, { status: 400 });
  const { data, error } = await supabaseServer.rpc("redeem_loyalty_reward", { p_customer_id: customerId, p_idempotency_key: key });
  if (error) return NextResponse.json({ error: "No hay una recompensa disponible" }, { status: 409 });
  return NextResponse.json(data);
}
