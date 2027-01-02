import { Resend } from "resend";
import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";

type WebhookEvent = {
  type?: string;
  created_at?: string;
  data?: { email_id?: string; to?: string[] | string; from?: string; [key: string]: unknown };
};

const eventMap: Record<string, string> = {
  "email.sent": "sent",
  "email.delivered": "delivered",
  "email.opened": "opened",
  "email.clicked": "clicked",
  "email.bounced": "bounced",
  "email.complained": "complained",
  "email.suppressed": "suppressed",
  "email.failed": "failed",
};

export async function POST(request: Request) {
  const secret = process.env.RESEND_WEBHOOK_SECRET;
  if (!secret) return NextResponse.json({ error: "Webhook no configurado" }, { status: 503 });
  const payload = await request.text();
  const id = request.headers.get("svix-id");
  const timestamp = request.headers.get("svix-timestamp");
  const signature = request.headers.get("svix-signature");
  if (!id || !timestamp || !signature) return NextResponse.json({ error: "Webhook inválido" }, { status: 400 });
  let event: WebhookEvent;
  try {
    const resend = new Resend(process.env.RESEND_API_KEY || "");
    event = resend.webhooks.verify({ payload, headers: { id, timestamp, signature }, webhookSecret: secret }) as unknown as WebhookEvent;
  } catch {
    return NextResponse.json({ error: "Webhook inválido" }, { status: 400 });
  }
  const eventType = eventMap[event.type || ""];
  if (!eventType) return NextResponse.json({ received: true });
  const providerEmailId = typeof event.data?.email_id === "string" ? event.data.email_id : null;
  const recipients = Array.isArray(event.data?.to) ? event.data.to : typeof event.data?.to === "string" ? [event.data.to] : [];
  const email = recipients[0]?.toLowerCase() || null;
  const { data: outbox } = providerEmailId ? await supabaseServer.from("email_outbox").select("id,campaign_id,customer_id,brand_id,to_email").eq("provider_message_id", providerEmailId).maybeSingle() : { data: null };
  const { error: eventError } = await supabaseServer.from("email_events").insert({ provider_event_id: id, provider_email_id: providerEmailId, event_type: eventType, email, outbox_id: outbox?.id || null, campaign_id: outbox?.campaign_id || null, payload: { type: event.type, createdAt: event.created_at || null }, occurred_at: event.created_at || new Date().toISOString() });
  if (eventError && eventError.code !== "23505") return NextResponse.json({ error: "No se pudo registrar el evento" }, { status: 503 });
  if (["bounced", "complained", "suppressed"].includes(eventType) && email) {
    await supabaseServer.from("email_suppressions").insert({ email, brand_id: null, reason: eventType === "complained" ? "complaint" : "bounce", source_event_id: id });
    const { data: customers } = await supabaseServer.from("customers").select("id").ilike("email", email).limit(20);
    for (const customer of customers || []) {
      for (const brandId of ["hanami", "mirador"] as const) {
        await supabaseServer.rpc("withdraw_customer_marketing_consent", { p_customer_id: customer.id, p_brand_id: brandId, p_source: `resend_${eventType}` });
      }
    }
  }
  return NextResponse.json({ received: true });
}
