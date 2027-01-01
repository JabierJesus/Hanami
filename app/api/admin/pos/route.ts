import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { requirePos } from "@/lib/admin-auth";
import { consumeRateLimit, limiterUnavailableResponse, rateLimitedResponse } from "@/lib/rate-limit";

export async function GET(request: Request) {
  const { authorized } = await requirePos();
  if (!authorized) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const { searchParams } = new URL(request.url);
  const locationId = searchParams.get("locationId");
  if (!locationId) return NextResponse.json({ error: "Falta el local" }, { status: 400 });
  const { data, error } = await supabaseServer.from("orders").select("id,order_number,total,status,payment_method,created_at,customers(name,phone),order_items(product_name,quantity,unit_price)").eq("location_id", locationId).eq("order_channel", "pos").order("created_at", { ascending: false }).limit(100);
  if (error) return NextResponse.json({ error: "No se pudo cargar el historial de ventas" }, { status: 500 });
  return NextResponse.json(data || []);
}

export async function POST(request: Request) {
  const { authorized } = await requirePos();

  if (!authorized) {
    return NextResponse.json(
      { error: "No autorizado" },
      { status: 401 }
    );
  }

  try {
    const limit = await consumeRateLimit(request, "admin_sensitive");
    if (limit && !limit.allowed) return rateLimitedResponse(limit);
  } catch {
    return limiterUnavailableResponse();
  }

  try {
    const body = await request.json();

    const {
      cart,
      paymentMethod,
      locationId,
      customerId,
      idempotencyKey,
    } = body;

    if (!Array.isArray(cart) || cart.length === 0) {
      return NextResponse.json(
        { error: "El carrito esta vacio" },
        { status: 400 }
      );
    }

    if (
      paymentMethod !== "efectivo" &&
      paymentMethod !== "tarjeta" &&
      paymentMethod !== "transferencia"
    ) {
      return NextResponse.json(
        { error: "Metodo de pago no valido" },
        { status: 400 }
      );
    }

    if (!locationId) {
      return NextResponse.json(
        { error: "Debes seleccionar un local" },
        { status: 400 }
      );
    }
    if (typeof idempotencyKey !== "string" || !/^[A-Za-z0-9._:-]{16,120}$/.test(idempotencyKey)) {
      return NextResponse.json({ error: "La venta requiere una clave de operación válida" }, { status: 400 });
    }

    const { data: existingAttempt, error: attemptReadError } = await supabaseServer
      .from("pos_transaction_attempts")
      .select("status,order_id,order_number,total,failure_reason")
      .eq("idempotency_key", idempotencyKey)
      .maybeSingle();
    if (attemptReadError) return NextResponse.json({ error: "No se pudo verificar el estado de la venta" }, { status: 503 });
    if (existingAttempt?.status === "completed") return NextResponse.json({ orderId: existingAttempt.order_id, orderNumber: existingAttempt.order_number, total: existingAttempt.total, recovered: true });
    if (existingAttempt && existingAttempt.status !== "failed") return NextResponse.json({ error: "Esta venta requiere revisión antes de intentar otra operación.", status: "reconciliation_required" }, { status: 409 });

    if (customerId) {
      const {
        data: customer,
        error: customerError,
      } = await supabaseServer
        .from("customers")
        .select("id")
        .eq("id", customerId)
        .single();

      if (customerError || !customer) {
        return NextResponse.json(
          {
            error:
              "El cliente seleccionado no existe",
          },
          { status: 400 }
        );
      }
    }

    const { error: attemptError } = await supabaseServer.from("pos_transaction_attempts").upsert({ idempotency_key: idempotencyKey, location_id: locationId, customer_id: customerId || null, payment_method: paymentMethod, cart, status: "pending", failure_reason: null, updated_at: new Date().toISOString() }, { onConflict: "idempotency_key" });
    if (attemptError) return NextResponse.json({ error: "No se pudo registrar la operación POS" }, { status: 503 });

    const {
      data,
      error,
    } = await supabaseServer.rpc(
      "create_pos_order",
      {
        p_cart: cart,
        p_payment_method: paymentMethod,
        p_location_id: locationId,
        p_customer_id:
          customerId || null,
      }
    );

    if (error) {
      console.error(
        "POS order error:",
        error
      );

      await supabaseServer.from("pos_transaction_attempts").update({ status: "failed", failure_reason: error.message.slice(0, 500), updated_at: new Date().toISOString() }).eq("idempotency_key", idempotencyKey);
      return NextResponse.json(
        {
          error:
            error.message ||
            "No se pudo completar la venta",
        },
        { status: 400 }
      );
    }
    const result = data as { orderId?: string; orderNumber?: number; total?: number };
    await supabaseServer.from("pos_transaction_attempts").update({ status: "completed", order_id: result.orderId || null, order_number: result.orderNumber || null, total: result.total || null, updated_at: new Date().toISOString() }).eq("idempotency_key", idempotencyKey);
    return NextResponse.json(data);
  } catch (error) {
    console.error(
      "POS API error:",
      error
    );

    return NextResponse.json(
      {
        error:
          "Error interno del servidor",
      },
      { status: 500 }
    );
  }
}
