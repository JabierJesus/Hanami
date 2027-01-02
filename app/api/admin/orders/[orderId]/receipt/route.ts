import { NextResponse } from "next/server";
import { requirePosLocation } from "@/lib/admin-auth";
import { supabaseServer } from "@/lib/supabase-server";
import { enqueueTransactionalOrderEmail, dispatchOutboxBatch } from "@/lib/email-outbox";
import { enforceRateLimit } from "@/lib/rate-limit";

async function getAuthorizedOrder(orderId: string) {
  const { data: order, error } = await supabaseServer.from("orders").select("id,order_number,status,payment_method,payment_status,total,created_at,location_id,storefront_brand,customers(name,email,phone),locations(name,address),order_items(product_name,quantity,unit_price,option)").eq("id", orderId).maybeSingle();
  if (error || !order || !order.location_id) return { order: null, allowed: false };
  const access = await requirePosLocation(order.location_id);
  return { order, allowed: access.authorized && access.locationAuthorized };
}

export async function GET(request: Request, { params }: { params: Promise<{ orderId: string }> }) {
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const { orderId } = await params;
  const { order, allowed } = await getAuthorizedOrder(orderId);
  if (!allowed) return NextResponse.json({ error: "No autorizado" }, { status: 403 });
  if (!order) return NextResponse.json({ error: "Pedido no encontrado" }, { status: 404 });
  return NextResponse.json({ receipt: order }, { headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(request: Request, { params }: { params: Promise<{ orderId: string }> }) {
  const limited = await enforceRateLimit(request, "admin_sensitive");
  if (limited) return limited;
  const { orderId } = await params;
  const { order, allowed } = await getAuthorizedOrder(orderId);
  if (!allowed) return NextResponse.json({ error: "No autorizado" }, { status: 403 });
  if (!order) return NextResponse.json({ error: "Pedido no encontrado" }, { status: 404 });
  const result = await enqueueTransactionalOrderEmail(orderId, "receipt");
  if (!result.queued) return NextResponse.json({ error: "El pedido no tiene un correo de cliente disponible" }, { status: 409 });
  const delivery = process.env.HANAMI_TRANSACTIONAL_EMAIL_ENABLED === "true" ? await dispatchOutboxBatch(1, { transactionalEnabled: true }) : { sent: 0, queued: 1, disabled: true };
  return NextResponse.json({ queued: true, delivery }, { status: 202, headers: { "Cache-Control": "no-store" } });
}
