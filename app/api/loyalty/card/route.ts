import { createHash } from "node:crypto";
import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { resolveBrandFromRequest } from "@/lib/brand-config";
import { enforceRateLimit } from "@/lib/rate-limit";

export async function GET(request: Request) {
  const limited = await enforceRateLimit(request, "public_order_tracking");
  if (limited) return limited;
  const token = new URL(request.url).searchParams.get("token")?.trim() || "";
  const brandId = resolveBrandFromRequest(request);
  if (!brandId || !/^[a-f0-9]{64}$/i.test(token)) return NextResponse.json({ error: "Enlace de fidelización inválido o vencido." }, { status: 410 });
  const tokenHash = createHash("sha256").update(token).digest("hex");
  const { data: access, error } = await supabaseServer.from("loyalty_access_tokens").select("id,customer_id,brand_id,expires_at").eq("token_hash", tokenHash).maybeSingle();
  if (error || !access || access.brand_id !== brandId || new Date(access.expires_at).getTime() <= Date.now()) return NextResponse.json({ error: "Enlace de fidelización inválido o vencido." }, { status: 410 });
  await supabaseServer.from("loyalty_access_tokens").update({ last_used_at: new Date().toISOString() }).eq("id", access.id);
  const [{ data: customer }, { data: state }] = await Promise.all([
    supabaseServer.from("customers").select("name").eq("id", access.customer_id).maybeSingle(),
    supabaseServer.from("customer_loyalty").select("program_id,qualifying_count,rewards_available").eq("customer_id", access.customer_id).maybeSingle(),
  ]);
  const { data: program } = state?.program_id ? await supabaseServer.from("loyalty_programs").select("name,qualifying_purchases,reward_description,reward_product_id,active").eq("id", state.program_id).maybeSingle() : { data: null };
  return NextResponse.json({ card: { customerName: customer?.name || "Cliente", brandId, qualifyingCount: state?.qualifying_count || 0, rewardsAvailable: state?.rewards_available || 0, program: program || null } }, { headers: { "Cache-Control": "private, no-store", "Referrer-Policy": "no-referrer" } });
}
