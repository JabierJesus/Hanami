import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { requirePosLocation } from "@/lib/admin-auth";
import { createPosRequestFingerprint } from "@/lib/pos-idempotency";
import { consumeRateLimit, limiterUnavailableResponse, rateLimitedResponse } from "@/lib/rate-limit";
import { enqueueTransactionalOrderEmail } from "@/lib/email-outbox";

export async function GET(request: Request) {
  const locationId = new URL(request.url).searchParams.get("locationId");
  if (!locationId) return NextResponse.json({ error: "Falta el local" }, { status: 400 });
  const access = await requirePosLocation(locationId);
  if (!access.authorized || !access.locationAuthorized) return NextResponse.json({ error: "No autorizado para este local" }, { status: 403 });
  const { data, error } = await supabaseServer.from("orders")
    .select("id,order_number,total,status,payment_method,created_at,customers(name,phone),order_items(product_name,quantity,unit_price)")
    .eq("location_id", locationId).eq("order_channel", "pos").order("created_at", { ascending: false }).limit(100);
  if (error) return NextResponse.json({ error: "No se pudo cargar el historial de ventas" }, { status: 500 });
  return NextResponse.json(data || [], { headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(request: Request) {
  try {
    const limit = await consumeRateLimit(request, "admin_sensitive");
    if (limit && !limit.allowed) return rateLimitedResponse(limit);
  } catch { return limiterUnavailableResponse(); }

  try {
    const body = await request.json() as Record<string, unknown>;
    const { cart, paymentMethod, locationId, customerId, idempotencyKey } = body;
    if (!Array.isArray(cart) || cart.length === 0) return NextResponse.json({ error: "El carrito esta vacio" }, { status: 400 });
    if (!(["efectivo", "tarjeta", "transferencia"] as unknown[]).includes(paymentMethod)) return NextResponse.json({ error: "Metodo de pago no valido" }, { status: 400 });
    if (typeof locationId !== "string" || !locationId) return NextResponse.json({ error: "Debes seleccionar un local" }, { status: 400 });
    if (typeof idempotencyKey !== "string" || !/^[A-Za-z0-9._:-]{16,120}$/.test(idempotencyKey)) return NextResponse.json({ error: "La venta requiere una clave de operación válida" }, { status: 400 });
    if (customerId !== undefined && customerId !== null && typeof customerId !== "string") return NextResponse.json({ error: "Cliente no válido" }, { status: 400 });

    const access = await requirePosLocation(locationId);
    if (!access.authorized || !access.userId || !access.locationAuthorized) return NextResponse.json({ error: "No autorizado para este local" }, { status: 403 });
    if (customerId) {
      const { data: customer } = await supabaseServer.from("customers").select("id").eq("id", customerId).maybeSingle();
      if (!customer) return NextResponse.json({ error: "El cliente seleccionado no existe" }, { status: 400 });
    }
    const requestFingerprint = createPosRequestFingerprint({ cart, paymentMethod, locationId, customerId: customerId || null });
    const { data, error } = await supabaseServer.rpc("create_pos_transaction", {
      p_actor_id: access.userId,
      p_cart: cart,
      p_payment_method: paymentMethod,
      p_location_id: locationId,
      p_customer_id: customerId || null,
      p_idempotency_key: idempotencyKey,
      p_request_fingerprint: requestFingerprint,
    });
    if (error) {
      console.error("POS transaction contract failed", { code: error.code });
      return NextResponse.json({ error: "No se pudo completar la venta" }, { status: 400 });
    }
    if ((data as { status?: string } | null)?.status === "reconciliation_required") return NextResponse.json({ error: "Esta venta requiere revisión antes de intentar otra operación.", status: "reconciliation_required" }, { status: 409 });
    if ((data as { status?: string } | null)?.status === "failed") return NextResponse.json({ error: "No se pudo completar la venta", status: "failed" }, { status: 400 });
    const orderId = data && typeof data === "object" && "orderId" in data && typeof data.orderId === "string" ? data.orderId : null;
    if (orderId) {
      try { await enqueueTransactionalOrderEmail(orderId, "receipt"); }
      catch (emailError) { console.error("POS receipt queue failed", { error: emailError instanceof Error ? emailError.name : "unknown" }); }
    }
    return NextResponse.json(data);
  } catch (error) {
    console.error("POS API error", { error: error instanceof Error ? error.name : "unknown" });
    return NextResponse.json({ error: "Error interno del servidor" }, { status: 500 });
  }
}
