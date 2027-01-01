import { NextResponse } from "next/server";
import { createHash } from "node:crypto";
import {
  createKlapOrder,
  getKlapWebhookUrl,
  KlapApiError,
} from "@/lib/klap";
import { supabaseServer } from "@/lib/supabase-server";
import { getRuntimeConfig } from "@/lib/runtime-config";
import { consumeRateLimit, correlationId, limiterUnavailableResponse, rateLimitedResponse } from "@/lib/rate-limit";
import { structuredError, structuredLog } from "@/lib/observability";
import { getTrustedOriginForRequest, isEligiblePickupLocation, resolveBrandFromRequest } from "@/lib/brand-config";

const MAX_NAME_LENGTH = 100;
const MAX_PHONE_LENGTH = 30;
const MAX_EMAIL_LENGTH = 254;
const MAX_PROMOTION_CODE_LENGTH = 50;
const MAX_CART_ITEMS = 50;
const uuidRegex =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const allowedPaymentMethods = [
  "tarjeta",
];

function stableSerialize(value: unknown): string {
  if (value === null || typeof value !== "object") {
    return JSON.stringify(value) ?? "null";
  }

  if (Array.isArray(value)) {
    return `[${value.map(stableSerialize).join(",")}]`;
  }

  const record = value as Record<string, unknown>;
  return `{${Object.keys(record)
    .sort()
    .map((key) => `${JSON.stringify(key)}:${stableSerialize(record[key])}`)
    .join(",")}}`;
}

function createRequestFingerprint(input: Record<string, unknown>): string {
  return createHash("sha256")
    .update(stableSerialize(input))
    .digest("hex");
}

const allowedOrderTypes = [
  "retiro",
];

export async function POST(request: Request) {
  try {
    const brandId = resolveBrandFromRequest(request);
    if (!brandId) {
      return NextResponse.json({ error: "Dominio de tienda no reconocido" }, { status: 421 });
    }
    const requestId = correlationId(request);
    let limit;
    try {
      limit = await consumeRateLimit(request, "checkout");
    } catch (error) {
      structuredError("checkout_rate_limiter_unavailable", error, { requestId });
      return limiterUnavailableResponse();
    }
    if (limit && !limit.allowed) return rateLimitedResponse(limit);
    structuredLog("checkout_started", { requestId });
    const runtimeConfig = getRuntimeConfig();
    const localCheckoutEnabled =
      runtimeConfig.hanamiEnv === "local" &&
      process.env.HANAMI_LOCAL_STAGING_CHECKOUT === "true";
    if (
      !runtimeConfig.sandboxCheckoutEnabled ||
      (runtimeConfig.hanamiEnv === "local" && !localCheckoutEnabled)
    ) {
      return NextResponse.json(
        {
          error:
            "El checkout online estará disponible cuando Klap esté integrado.",
        },
        { status: 503 }
      );
    }

    const idempotencyKey = request.headers.get("Idempotency-Key")?.trim();

    if (!idempotencyKey || idempotencyKey.length < 16 || idempotencyKey.length > 200) {
      return NextResponse.json(
        { error: "Falta una clave de idempotencia válida." },
        { status: 400 }
      );
    }

    let body: unknown;

    try {
      body = await request.json();
    } catch {
      return NextResponse.json(
        { error: "El cuerpo de la solicitud no es válido" },
        { status: 400 }
      );
    }

    if (
      typeof body !== "object" ||
      body === null ||
      Array.isArray(body)
    ) {
      return NextResponse.json(
        { error: "Datos del pedido inválidos" },
        { status: 400 }
      );
    }

    const {
      name,
      phone,
      email,
      birthday,
      marketingConsent,
      orderType,
      orderTime,
      paymentMethod,
      cart,
      total,
      locationId,
      promotionCode,
    } = body as Record<string, unknown>;

    if (
      typeof name !== "string" ||
      typeof paymentMethod !== "string" ||
      typeof locationId !== "string" ||
      !Array.isArray(cart) ||
      cart.length === 0
    ) {
      return NextResponse.json(
        { error: "Faltan datos del pedido" },
        { status: 400 }
      );
    }

    const cleanName = name.trim();

    if (phone !== undefined && phone !== null && typeof phone !== "string") {
      return NextResponse.json(
        { error: "El teléfono no es válido" },
        { status: 400 },
      );
    }

    const cleanPhone = typeof phone === "string" ? phone.trim() || null : null;

    if (!cleanName) {
      return NextResponse.json(
        { error: "El nombre es obligatorio" },
        { status: 400 }
      );
    }

    if (cleanName.length > MAX_NAME_LENGTH) {
      return NextResponse.json(
        { error: "El nombre es demasiado largo" },
        { status: 400 }
      );
    }

    if (cleanPhone && cleanPhone.length > MAX_PHONE_LENGTH) {
      return NextResponse.json(
        { error: "El teléfono es demasiado largo" },
        { status: 400 }
      );
    }

    if (!uuidRegex.test(locationId)) {
      return NextResponse.json(
        { error: "Identificador de local inválido" },
        { status: 400 }
      );
    }

    if (!allowedPaymentMethods.includes(paymentMethod)) {
      return NextResponse.json(
        { error: "Método de pago no válido" },
        { status: 400 }
      );
    }

    const cleanOrderType =
      typeof orderType === "string"
        ? orderType
        : "retiro";

    if (!allowedOrderTypes.includes(cleanOrderType)) {
      return NextResponse.json(
        { error: "Tipo de pedido no válido" },
        { status: 400 }
      );
    }

    if (cart.length > MAX_CART_ITEMS) {
      return NextResponse.json(
        { error: "El pedido contiene demasiados productos" },
        { status: 400 }
      );
    }

    if (typeof email !== "string") {
      return NextResponse.json(
        { error: "El correo electrónico es obligatorio" },
        { status: 400 }
      );
    }

    const cleanEmail = email.trim();

    if (!cleanEmail) {
      return NextResponse.json(
        { error: "El correo electrónico es obligatorio" },
        { status: 400 },
      );
    }

    if (cleanEmail.length > MAX_EMAIL_LENGTH) {
      return NextResponse.json(
        { error: "El correo electrónico es demasiado largo" },
        { status: 400 }
      );
    }

    if (
      birthday !== undefined &&
      birthday !== null &&
      typeof birthday !== "string"
    ) {
      return NextResponse.json(
        { error: "La fecha de nacimiento no es válida" },
        { status: 400 }
      );
    }

    if (
      marketingConsent !== undefined &&
      typeof marketingConsent !== "boolean"
    ) {
      return NextResponse.json(
        { error: "Consentimiento de marketing inválido" },
        { status: 400 }
      );
    }

    if (
      promotionCode !== undefined &&
      promotionCode !== null &&
      typeof promotionCode !== "string"
    ) {
      return NextResponse.json(
        { error: "Código de promoción inválido" },
        { status: 400 }
      );
    }

    const cleanPromotionCode =
      typeof promotionCode === "string"
        ? promotionCode.trim()
        : null;

    if (
      cleanPromotionCode &&
      cleanPromotionCode.length > MAX_PROMOTION_CODE_LENGTH
    ) {
      return NextResponse.json(
        { error: "Código de promoción demasiado largo" },
        { status: 400 }
      );
    }

    const requestFingerprint = createRequestFingerprint({
      name: cleanName,
      phone: cleanPhone,
      email: cleanEmail,
      birthday:
        typeof birthday === "string" ? birthday : null,
      marketingConsent: marketingConsent === true,
      orderType: cleanOrderType,
      orderTime:
        typeof orderTime === "string" && orderTime
          ? orderTime
          : null,
      paymentMethod,
      cart,
      locationId,
      promotionCode: cleanPromotionCode,
      storefrontBrand: brandId,
    });

    // 1. Verificar que el local exista y esté activo
    const { data: location, error: locationError } =
      await supabaseServer
        .from("locations")
        .select("id, name, active")
        .eq("id", locationId)
        .single();

    if (locationError || !location) {
      return NextResponse.json(
        { error: "El local seleccionado no existe" },
        { status: 400 }
      );
    }

    if (!location.active) {
      return NextResponse.json(
        { error: "El local seleccionado no está activo" },
        { status: 400 }
      );
    }

    if (!isEligiblePickupLocation(brandId, locationId)) {
      return NextResponse.json(
        { error: "El local no está disponible para esta tienda" },
        { status: 400 },
      );
    }

    // 2. Buscar o crear cliente
    let customer;

    let { data: existingCustomer, error: existingCustomerError } =
      await supabaseServer
      .from("customers")
      .select(
        "id, name, phone, email, birthday, marketing_consent, marketing_consent_at"
      )
      .ilike("email", cleanEmail)
      .maybeSingle();

    if (!existingCustomer && !existingCustomerError && cleanPhone) {
      const phoneLookup = await supabaseServer
        .from("customers")
        .select(
          "id, name, phone, email, birthday, marketing_consent, marketing_consent_at",
        )
        .eq("phone", cleanPhone)
        .maybeSingle();
      existingCustomer = phoneLookup.data;
      existingCustomerError = phoneLookup.error;
    }

    if (existingCustomerError) {
      console.error(
        "ERROR BUSCANDO CLIENTE:",
        existingCustomerError
      );

      return NextResponse.json(
        { error: "No se pudo buscar el cliente" },
        { status: 500 }
      );
    }

    const wantsMarketing = marketingConsent === true;

    if (existingCustomer) {
      let marketingConsentAt =
        existingCustomer.marketing_consent_at || null;

      if (
        wantsMarketing &&
        !existingCustomer.marketing_consent
      ) {
        marketingConsentAt = new Date().toISOString();
      }

      if (!wantsMarketing) {
        marketingConsentAt = null;
      }

      const {
        data: updatedCustomer,
        error: updateCustomerError,
      } = await supabaseServer
        .from("customers")
        .update({
          name: cleanName,
          email:
            cleanEmail ||
            existingCustomer.email ||
            null,
          birthday:
            typeof birthday === "string" && birthday
              ? birthday
              : null,
          marketing_consent: wantsMarketing,
          marketing_consent_at: marketingConsentAt,
        })
        .eq("id", existingCustomer.id)
        .select()
        .single();

      if (updateCustomerError) {
        console.error(
          "ERROR ACTUALIZANDO CLIENTE:",
          updateCustomerError
        );

        return NextResponse.json(
          { error: "No se pudo actualizar el cliente" },
          { status: 500 }
        );
      }

      customer = updatedCustomer;
    } else {
      const marketingConsentAt = wantsMarketing
        ? new Date().toISOString()
        : null;

      const {
        data: newCustomer,
        error: customerError,
      } = await supabaseServer
        .from("customers")
        .insert({
          name: cleanName,
          phone: cleanPhone,
          email: cleanEmail || null,
          birthday:
            typeof birthday === "string" && birthday
              ? birthday
              : null,
          marketing_consent: wantsMarketing,
          marketing_consent_at: marketingConsentAt,
          hanami_id:
            "HN-" +
            crypto.randomUUID()
              .replace(/-/g, "")
              .substring(0, 6)
              .toUpperCase(),
        })
        .select()
        .single();

      if (customerError) {
        console.error(
          "ERROR CREANDO CLIENTE:",
          customerError
        );

        return NextResponse.json(
          { error: "No se pudo crear el cliente" },
          { status: 500 }
        );
      }

      customer = newCustomer;
    }

    const { data: unresolvedPayments, error: unresolvedPaymentsError } =
      await supabaseServer
        .from("orders")
        .select("id")
        .eq("customer_id", customer.id)
        .eq("order_channel", "online")
        .eq("payment_status", "unknown")
        .limit(1);

    if (unresolvedPaymentsError) {
      console.error("ERROR VERIFICANDO PAGOS PENDIENTES:", unresolvedPaymentsError);
      return NextResponse.json(
        { error: "No se pudo verificar el estado de pagos anteriores" },
        { status: 500 },
      );
    }

    if (unresolvedPayments?.length) {
      return NextResponse.json(
        {
          error:
            "Existe un pago anterior cuyo resultado requiere verificación antes de iniciar otro checkout.",
        },
        { status: 409 },
      );
    }

    // 3. Crear pedido mediante la función transaccional.
    // El RPC vuelve a validar productos, precios, stock,
    // promociones y total en el servidor.
    const { data, error } =
      await supabaseServer.rpc(
        "create_online_order_for_brand",
        {
          p_cart: cart,
          p_total:
            typeof total === "number"
              ? total
              : 0,
          p_payment_method: paymentMethod,
          p_location_id: locationId,
          p_customer_id: customer.id,
          p_order_type: cleanOrderType,
          p_order_time:
            typeof orderTime === "string" &&
            orderTime
              ? orderTime
              : null,
          p_promotion_code:
            cleanPromotionCode,
          p_idempotency_key: idempotencyKey,
          p_request_fingerprint: requestFingerprint,
          p_storefront_brand: brandId,
        }
      );

    if (error) {
      console.error(
        "ERROR CREANDO PEDIDO ONLINE:",
        error
      );

      return NextResponse.json(
        {
          error:
            error.message ||
            "No se pudo crear el pedido",
        },
        { status: 400 }
      );
    }

    const orderId =
      data && typeof data === "object" && "orderId" in data && typeof data.orderId === "string"
        ? data.orderId
        : null;
    if (!orderId) {
      return NextResponse.json({ error: "No se pudo identificar el pedido creado" }, { status: 500 });
    }

    const { data: payment, error: paymentError } = await supabaseServer.rpc(
      "create_payment_attempt",
      {
        p_order_id: orderId,
        p_idempotency_key: idempotencyKey,
      },
    );
    if (paymentError || !payment?.id) {
      return NextResponse.json({ error: "No se pudo iniciar el intento de pago" }, { status: 502 });
    }

    if (payment.status === "unknown") {
      return NextResponse.json(
        { error: "El resultado del pago anterior requiere verificación." },
        { status: 409 },
      );
    }

    if (payment.status === "rejected") {
      return NextResponse.json(
        {
          error:
            "El pago anterior fue rechazado. Inicia un nuevo checkout para volver a intentarlo.",
        },
        { status: 409 },
      );
    }

    if (payment.status === "approved" || payment.status === "late_approved") {
      return NextResponse.json(
        { error: "El pedido ya tiene un pago aprobado." },
        { status: 409 },
      );
    }

    const trustedOrigin = getTrustedOriginForRequest(request, brandId);
    if (!trustedOrigin) {
      return NextResponse.json({ error: "Origen de tienda no autorizado" }, { status: 421 });
    }
    const returnUrl = `${trustedOrigin}/confirmacion?pedido=${encodeURIComponent(orderId)}`;
    try {
      const klap = await createKlapOrder({
        referenceId: orderId,
        idempotencyKey: payment.id,
        amount: payment.amount,
        user: { email: cleanEmail, country: "CL" },
        returnUrl,
        cancelUrl: returnUrl,
        webhookValidationUrl: getKlapWebhookUrl("validation"),
        webhookConfirmUrl: getKlapWebhookUrl("confirm"),
        webhookRejectUrl: getKlapWebhookUrl("reject"),
      });

      const { error: referenceError } = await supabaseServer.rpc(
        "set_payment_provider_reference",
        {
          p_payment_id: payment.id,
          p_provider_reference: klap.order_id,
        },
      );
      if (referenceError) throw new Error("No se pudo vincular el pago con Klap");

      return NextResponse.json({
        ...data,
        paymentId: payment.id,
        klapOrderId: klap.order_id,
        redirectUrl: klap.redirect_url,
      });
    } catch (error) {
      if (error instanceof KlapApiError) {
        structuredError("klap_create_order_rejected", error, {
          requestId,
          status: error.status,
          code: error.providerCode,
          message: error.providerMessage,
        });
      }
      if (error instanceof KlapApiError && error.status < 500) {
        await supabaseServer.rpc("reject_payment", {
          p_payment_id: payment.id,
          p_reason: "klap_order_creation_rejected",
        });
      } else {
        await supabaseServer.rpc("mark_payment_unknown", {
          p_payment_id: payment.id,
          p_reason: "klap_order_creation_outcome_unknown",
        });
      }
      return NextResponse.json(
        { error: "No se pudo iniciar el pago con Klap" },
        { status: 502 },
      );
    }
  } catch (error) {
    structuredError("checkout_failed", error);

    return NextResponse.json(
      { error: "Error interno del servidor" },
      { status: 500 }
    );
  }
}
