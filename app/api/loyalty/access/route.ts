import { createHash, randomBytes } from "node:crypto";
import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { enforceRateLimit } from "@/lib/rate-limit";
import { publicBrandBaseUrl } from "@/lib/marketing";
import { enqueueLoyaltyAccessEmail } from "@/lib/email-outbox";

const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export async function POST(request: Request) {
  const limited = await enforceRateLimit(request, "privacy_request");
  if (limited) return limited;
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  const email = typeof body?.email === "string" ? body.email.trim().toLowerCase() : "";
  const brandId = body?.brandId === "hanami" || body?.brandId === "mirador" ? body.brandId : null;
  if (!brandId || email.length > 254 || !emailRegex.test(email)) return NextResponse.json({ error: "Ingresa un correo válido." }, { status: 400 });
  const publicBaseUrl = publicBrandBaseUrl(brandId, request);
  if (!publicBaseUrl) return NextResponse.json({ error: "El acceso seguro no está configurado para esta tienda." }, { status: 503 });
  const { data: customers, error: lookupError } = await supabaseServer.from("customers").select("id").ilike("email", email).limit(1);
  if (lookupError) return NextResponse.json({ error: "No se pudo procesar la solicitud." }, { status: 503 });
  if (!customers?.[0]) return NextResponse.json({ message: "Si existe una cuenta con ese correo, recibirás un enlace seguro." }, { headers: { "Cache-Control": "no-store" } });
  const token = randomBytes(32).toString("hex");
  const tokenHash = createHash("sha256").update(token).digest("hex");
  const { error: insertError } = await supabaseServer.from("loyalty_access_tokens").insert({ token_hash: tokenHash, customer_id: customers[0].id, brand_id: brandId, expires_at: new Date(Date.now() + 15 * 60_000).toISOString() });
  if (insertError) return NextResponse.json({ error: "No se pudo preparar el acceso seguro." }, { status: 503 });
  try {
    await enqueueLoyaltyAccessEmail({ customerId: customers[0].id, brandId, tokenHash, token, publicBaseUrl });
  } catch (error) {
    console.error("Loyalty access email queue failed", { error: error instanceof Error ? error.name : "unknown" });
    await supabaseServer.from("loyalty_access_tokens").delete().eq("token_hash", tokenHash);
    return NextResponse.json({ error: "No se pudo preparar el acceso seguro." }, { status: 503 });
  }
  return NextResponse.json({ message: "Si existe una cuenta con ese correo, recibirás un enlace seguro." }, { headers: { "Cache-Control": "no-store" } });
}
