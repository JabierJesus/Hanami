import { createHash } from "node:crypto";
import { NextResponse } from "next/server";
import { isValidKlapWebhookSignature } from "@/lib/klap";
import { supabaseServer } from "@/lib/supabase-server";
import { correlationId, enforceRateLimit } from "@/lib/rate-limit";
import { structuredLog } from "@/lib/observability";
import { getRuntimeConfig } from "@/lib/runtime-config";
import { enqueueTransactionalOrderEmail } from "@/lib/email-outbox";

export const runtime = "nodejs";

type ConfirmPayload = {
  order_id?: string;
  reference_id?: string;
  mc_code?: string;
  amount?: string;
};

type RejectPayload = {
  order_id?: string;
  reference_id?: string;
  code?: string;
  message?: string;
};

function jsonError(status: number) {
  return NextResponse.json({ error: "Webhook no autorizado" }, { status });
}

async function invalidWebhookResponse(request: Request, status: number, reason: string, requestId: string) {
  const limited = await enforceRateLimit(request, "webhook_invalid");
  if (limited) return limited;
  structuredLog("klap_webhook_rejected", { requestId, reason });
  return jsonError(status);
}

async function recordEvent(eventKey: string, eventType: string, payload: unknown, paymentId: string | null) {
  const fingerprint = createHash("sha256").update(JSON.stringify(payload)).digest("hex");
  const { data, error } = await supabaseServer.rpc("record_payment_event", {
    p_event_key: eventKey,
    p_event_type: eventType,
    p_payload_fingerprint: fingerprint,
    p_payment_id: paymentId,
    p_metadata: { provider: "klap" },
  });
  if (error) throw new Error("No se pudo registrar el evento de pago");
  return data;
}

export async function POST(request: Request) {
  const requestId = correlationId(request);
  try {
    if (getRuntimeConfig().klapEnv !== "sandbox") {
      return jsonError(404);
    }
  } catch {
    return jsonError(503);
  }
  const route = new URL(request.url).searchParams.get("event") ?? "";
  let payload: ConfirmPayload | RejectPayload | Record<string, unknown>;
  try {
    payload = (await request.json()) as ConfirmPayload | RejectPayload;
  } catch {
    return invalidWebhookResponse(request, 400, "invalid_json", requestId);
  }

  const referenceId = typeof payload.reference_id === "string" ? payload.reference_id : "";
  const klapOrderId = typeof payload.order_id === "string" ? payload.order_id : "";
  if (!referenceId) return invalidWebhookResponse(request, 400, "missing_reference", requestId);

  if (route === "validation") {
    const { data: order, error } = await supabaseServer
      .from("orders")
      .select("id")
      .eq("id", referenceId)
      .eq("order_channel", "online")
      .maybeSingle();
    if (error) return jsonError(500);
    if (!order) return jsonError(404);
    return NextResponse.json({ status: "ok" });
  }
  if (!klapOrderId) return invalidWebhookResponse(request, 400, "missing_provider_reference", requestId);
  if (route !== "confirm" && route !== "reject") return invalidWebhookResponse(request, 404, "invalid_event_route", requestId);
  if (!isValidKlapWebhookSignature(referenceId, klapOrderId, request.headers.get("Apikey"))) {
    return invalidWebhookResponse(request, 401, "invalid_signature", requestId);
  }

  const { data: payment, error: paymentError } = await supabaseServer.rpc(
    "get_payment_for_provider_reference",
    { p_order_id: referenceId, p_provider_reference: klapOrderId },
  );
  if (paymentError || !payment) {
    structuredLog("klap_webhook_rejected", { requestId, route, reason: "unknown_reference" });
    return jsonError(404);
  }

  const eventKey = `klap:${route}:${klapOrderId}`;
  const event = await recordEvent(eventKey, `klap_${route}`, payload, payment.id);
  if (event.processing_status === "applied") {
    structuredLog("klap_webhook_duplicate", { requestId, route });
    return NextResponse.json({ status: "ok" });
  }
  if (event.processing_status === "needs_reconciliation") {
    return jsonError(409);
  }

  if (route === "confirm") {
    const amount = Number((payload as ConfirmPayload).amount);
    if (!Number.isInteger(amount) || amount !== payment.amount) return jsonError(422);
    const { error } = await supabaseServer.rpc("approve_payment", {
      p_payment_id: payment.id,
      p_provider_reference: klapOrderId,
      p_verified_amount: amount,
    });
    if (error) return jsonError(422);
    try {
      await enqueueTransactionalOrderEmail(referenceId, "order_confirmation");
    } catch (emailError) {
      structuredLog("transactional_email_queue_failed", { requestId, kind: "order_confirmation", error: emailError instanceof Error ? emailError.name : "unknown" });
    }
  } else {
    const rejection = (payload as RejectPayload).message || (payload as RejectPayload).code || "klap_rejected";
    const { error } = await supabaseServer.rpc("reject_payment", {
      p_payment_id: payment.id,
      p_reason: rejection.slice(0, 200),
    });
    if (error) return jsonError(422);
  }

  await supabaseServer.rpc("transition_payment_event", {
    p_event_key: eventKey,
    p_processing_status: "applied",
  });
  structuredLog("klap_webhook_applied", { requestId, route });
  return NextResponse.json({ status: "ok" });
}
