import { Resend } from "resend";
import { supabaseServer } from "@/lib/supabase-server";
import { getBrandConfig, type BrandId } from "@/lib/brand-config";
import { marketingSender, renderMarketingTemplate } from "@/lib/marketing";
import { buildLoyaltyAccessEmail, buildTransactionalEmail, type ReceiptEmailData } from "@/lib/email-templates";

type OutboxRow = {
  id: string;
  event_key: string;
  kind: "transactional" | "marketing";
  brand_id: BrandId;
  customer_id: string | null;
  campaign_id: string | null;
  recipient_id: string | null;
  to_email: string;
  from_email: string | null;
  subject: string;
  template_html: string;
  template_text: string;
  payload: Record<string, unknown>;
  attempts: number;
};

function transactionalSender(brandId: BrandId) {
  return (brandId === "hanami" ? process.env.HANAMI_EMAIL_FROM : process.env.MIRADOR_EMAIL_FROM) || null;
}

function retryAt(attempts: number) {
  return new Date(Date.now() + Math.min(30 * 60_000, 2 ** Math.max(0, attempts) * 15_000)).toISOString();
}

async function markFailed(row: OutboxRow, message: string) {
  await supabaseServer.from("email_outbox").update({ status: "failed", last_error: message.slice(0, 500), next_attempt_at: retryAt(row.attempts) }).eq("id", row.id);
  if (row.recipient_id) await supabaseServer.from("marketing_campaign_recipients").update({ status: "failed", attempts: row.attempts, last_error: message.slice(0, 500) }).eq("id", row.recipient_id);
}

async function suppressIfNeeded(row: OutboxRow) {
  if (row.kind !== "marketing" || !row.customer_id) return false;
  const [{ data: consent }, { data: suppression }] = await Promise.all([
    supabaseServer.from("customer_brand_consents").select("marketing_consent").eq("customer_id", row.customer_id).eq("brand_id", row.brand_id).maybeSingle(),
    supabaseServer.from("email_suppressions").select("id").ilike("email", row.to_email.toLowerCase()).or(`brand_id.is.null,brand_id.eq.${row.brand_id}`).limit(1).maybeSingle(),
  ]);
  if (consent?.marketing_consent === true && !suppression) return false;
  await supabaseServer.from("email_outbox").update({ status: "suppressed", last_error: "marketing consent withdrawn or recipient suppressed" }).eq("id", row.id);
  if (row.recipient_id) await supabaseServer.from("marketing_campaign_recipients").update({ status: "suppressed", last_error: "marketing consent withdrawn or recipient suppressed" }).eq("id", row.recipient_id);
  return true;
}

export async function dispatchOutboxBatch(limit = 25, options: { marketingEnabled?: boolean; transactionalEnabled?: boolean } = {}) {
  const marketingEnabled = options.marketingEnabled ?? process.env.HANAMI_MARKETING_SENDING_ENABLED === "true";
  const transactionalEnabled = options.transactionalEnabled ?? process.env.HANAMI_TRANSACTIONAL_EMAIL_ENABLED === "true";
  const { data, error } = await supabaseServer.rpc("claim_email_outbox", { p_limit: Math.min(Math.max(limit, 1), 50) });
  if (error) throw new Error("No se pudo reclamar la cola de correo");
  const rows = (data || []) as OutboxRow[];
  const results = { claimed: rows.length, sent: 0, failed: 0, suppressed: 0, skipped: 0 };
  if (!rows.length) return results;
  const resend = process.env.RESEND_API_KEY ? new Resend(process.env.RESEND_API_KEY) : null;
  for (const row of rows) {
    if ((row.kind === "marketing" && !marketingEnabled) || (row.kind === "transactional" && !transactionalEnabled)) {
      await supabaseServer.from("email_outbox").update({ status: "queued", attempts: Math.max(0, row.attempts - 1), next_attempt_at: new Date(Date.now() + 60_000).toISOString(), last_error: "sending disabled by runtime configuration" }).eq("id", row.id);
      results.skipped += 1;
      continue;
    }
    if (await suppressIfNeeded(row)) {
      results.suppressed += 1;
      continue;
    }
    const from = row.from_email || (row.kind === "marketing" ? marketingSender(row.brand_id) : transactionalSender(row.brand_id));
    if (!from) {
      await markFailed(row, `missing sender for ${row.brand_id}`);
      results.failed += 1;
      continue;
    }
    try {
      const rendered = row.kind === "marketing"
        ? renderMarketingTemplate(row.template_html, row.template_text, {
          customerName: typeof row.payload.customerName === "string" ? row.payload.customerName : undefined,
          couponCode: typeof row.payload.couponCode === "string" ? row.payload.couponCode : null,
          unsubscribeUrl: typeof row.payload.unsubscribeUrl === "string" ? row.payload.unsubscribeUrl : "",
        })
        : { html: row.template_html, text: row.template_text };
      let providerMessageId = `mock:${row.id}`;
      if (process.env.HANAMI_EMAIL_PROVIDER !== "mock") {
        if (!resend) throw new Error("RESEND_API_KEY is required for real email sending");
        const result = await resend.emails.send({ from, to: [row.to_email], subject: row.subject, html: rendered.html, text: rendered.text }, { idempotencyKey: row.event_key });
        if (result.error || !result.data?.id) throw new Error(result.error?.name || "Resend rejected the email");
        providerMessageId = result.data.id;
      }
      await supabaseServer.from("email_outbox").update({ status: "sent", provider_message_id: providerMessageId, sent_at: new Date().toISOString(), last_error: null }).eq("id", row.id);
      if (row.recipient_id) await supabaseServer.from("marketing_campaign_recipients").update({ status: "sent", provider_message_id: providerMessageId, sent_at: new Date().toISOString() }).eq("id", row.recipient_id);
      results.sent += 1;
    } catch (error) {
      await markFailed(row, error instanceof Error ? error.message : "email delivery failed");
      results.failed += 1;
    }
  }
  if (rows.some((row) => row.campaign_id)) {
    const campaignIds = [...new Set(rows.map((row) => row.campaign_id).filter((id): id is string => Boolean(id)))];
    for (const campaignId of campaignIds) {
      const { data: campaignOutbox } = await supabaseServer.from("email_outbox").select("status,attempts").eq("campaign_id", campaignId);
      const pending = (campaignOutbox || []).some((item) => item.status === "queued" || item.status === "sending" || (item.status === "failed" && Number(item.attempts) < 5));
      const failed = (campaignOutbox || []).some((item) => item.status === "failed");
      if (!pending) {
        await supabaseServer.from("marketing_campaigns").update({ status: failed ? "failed" : "completed", completed_at: new Date().toISOString(), updated_at: new Date().toISOString(), failure_reason: failed ? "Uno o más mensajes agotaron sus reintentos" : null }).eq("id", campaignId).eq("status", "sending");
      }
    }
  }
  return results;
}

export async function enqueueTransactionalOrderEmail(orderId: string, kind: "order_confirmation" | "receipt" | "pickup_ready") {
  const { data: order, error } = await supabaseServer.from("orders").select("id,order_number,status,payment_method,total,customer_id,storefront_brand,customers(name,email),locations(name,address),order_items(product_name,quantity,unit_price)").eq("id", orderId).maybeSingle();
  if (error || !order || !order.customer_id) return { queued: false };
  const customer = Array.isArray(order.customers) ? order.customers[0] : order.customers as { name?: string; email?: string | null } | null;
  if (!customer?.email) return { queued: false };
  const location = Array.isArray(order.locations) ? order.locations[0] : order.locations as { name?: string; address?: string | null } | null;
  const items = (Array.isArray(order.order_items) ? order.order_items : []) as Array<{ product_name: string; quantity: number; unit_price: number }>;
  const brandId = (order.storefront_brand === "mirador" ? "mirador" : "hanami") as BrandId;
  const data: ReceiptEmailData = { brandId, brandName: getBrandConfig(brandId).displayName, customerName: customer.name || "cliente", orderNumber: Number(order.order_number), orderStatus: order.status, paymentMethod: order.payment_method, total: Number(order.total), locationName: location?.name || "local", locationAddress: location?.address, items: items.map((item) => ({ productName: item.product_name, quantity: item.quantity, unitPrice: item.unit_price })) };
  const email = buildTransactionalEmail(kind, data);
  const eventKey = `transactional:${kind}:${orderId}`;
  const { error: insertError } = await supabaseServer.from("email_outbox").upsert({ event_key: eventKey, kind: "transactional", brand_id: brandId, customer_id: order.customer_id, to_email: customer.email.toLowerCase(), subject: email.subject, template_html: email.html, template_text: email.text, payload: {}, status: "queued", next_attempt_at: new Date().toISOString() }, { onConflict: "event_key", ignoreDuplicates: true });
  if (insertError) throw new Error("No se pudo preparar el correo transaccional");
  return { queued: true, eventKey };
}

export async function enqueueLoyaltyAccessEmail(input: { customerId: string; brandId: BrandId; tokenHash: string; token: string; publicBaseUrl: string }) {
  const { data: customer, error: customerError } = await supabaseServer.from("customers").select("name,email").eq("id", input.customerId).maybeSingle();
  if (customerError || !customer?.email) return { queued: false };
  const brandName = getBrandConfig(input.brandId).displayName;
  const email = buildLoyaltyAccessEmail(brandName, customer.name || "cliente", `${input.publicBaseUrl}/fidelidad#token=${encodeURIComponent(input.token)}`);
  const eventKey = `loyalty-access:${input.tokenHash}`;
  const { error } = await supabaseServer.from("email_outbox").upsert({ event_key: eventKey, kind: "transactional", brand_id: input.brandId, customer_id: input.customerId, to_email: customer.email.toLowerCase(), subject: email.subject, template_html: email.html, template_text: email.text, payload: {}, status: "queued", next_attempt_at: new Date().toISOString() }, { onConflict: "event_key", ignoreDuplicates: true });
  if (error) throw new Error("No se pudo preparar el acceso de fidelización");
  return { queued: true, eventKey };
}
