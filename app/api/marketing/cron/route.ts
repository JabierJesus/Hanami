import { timingSafeEqual } from "node:crypto";
import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase-server";
import { dispatchOutboxBatch } from "@/lib/email-outbox";
import { publicBrandBaseUrl } from "@/lib/marketing";

type Candidate = { id: string; eventKey: string };

function secretMatches(actual: string | null, expected: string | undefined) {
  if (!actual || !expected) return false;
  const left = Buffer.from(actual); const right = Buffer.from(expected);
  return left.length === right.length && timingSafeEqual(left, right);
}

function localDate() {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "America/Santiago", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
}

export async function POST(request: Request) {
  if (!secretMatches(request.headers.get("authorization")?.replace(/^Bearer\s+/i, "") || null, process.env.HANAMI_MARKETING_CRON_SECRET)) return NextResponse.json({ error: "No autorizado" }, { status: 401 });
  const { data: rules, error } = await supabaseServer.from("crm_automation_rules").select("id,brand_id,trigger_type,campaign_id,config").eq("active", true).limit(50);
  if (error) return NextResponse.json({ error: "No se pudieron cargar las automatizaciones" }, { status: 503 });
  const date = localDate(); let queued = 0; let skipped = 0;
  for (const rule of rules || []) {
    const config = (rule.config || {}) as Record<string, unknown>;
    const { data: consents } = await supabaseServer.from("customer_brand_consents").select("customer_id").eq("brand_id", rule.brand_id).eq("marketing_consent", true).limit(5000);
    const customerIds = (consents || []).map((row) => row.customer_id);
    if (!customerIds.length) continue;
    const { data: customers } = await supabaseServer.from("customers").select("id,birthday").in("id", customerIds).not("email", "is", null).limit(5000);
    const { data: orders } = await supabaseServer.from("orders").select("id,customer_id,total,created_at,status,storefront_brand").in("customer_id", customerIds).eq("status", "completed").limit(10000);
    const byCustomer = new Map<string, typeof orders>();
    for (const order of orders || []) { if ((order.storefront_brand || "hanami") !== rule.brand_id) continue; const list = byCustomer.get(order.customer_id) || []; list.push(order); byCustomer.set(order.customer_id, list); }
    const candidates: Candidate[] = [];
    for (const customer of customers || []) {
      const customerOrders = (byCustomer.get(customer.id) || []).sort((a, b) => String(a.created_at).localeCompare(String(b.created_at)));
      if (rule.trigger_type === "birthday") {
        const birthday = typeof customer.birthday === "string" ? customer.birthday.slice(5) : "";
        if (birthday === date.slice(5)) candidates.push({ id: customer.id, eventKey: `birthday:${rule.id}:${customer.id}:${date}` });
      } else if (rule.trigger_type === "first_purchase") {
        const first = customerOrders[0]; if (first && customerOrders.length === 1) candidates.push({ id: customer.id, eventKey: `first-purchase:${rule.id}:${first.id}` });
      } else if (rule.trigger_type === "inactivity") {
        const days = Number(config.days); const last = customerOrders.at(-1); if (Number.isInteger(days) && days > 0 && (!last || new Date(last.created_at).getTime() < Date.now() - days * 86400000)) candidates.push({ id: customer.id, eventKey: `inactivity:${rule.id}:${customer.id}:${last?.created_at || "never"}` });
      } else if (rule.trigger_type === "vip_spend") {
        const threshold = Number(config.minimumSpend); const spend = customerOrders.reduce((sum, order) => sum + Number(order.total || 0), 0); if (Number.isInteger(threshold) && threshold > 0 && spend >= threshold) candidates.push({ id: customer.id, eventKey: `vip:${rule.id}:${customer.id}:${threshold}` });
      }
    }
    if (rule.trigger_type === "loyalty_milestone") {
      const { data: loyalty } = await supabaseServer.from("customer_loyalty").select("customer_id,updated_at,rewards_available").in("customer_id", customerIds).gt("rewards_available", 0);
      for (const state of loyalty || []) candidates.push({ id: state.customer_id, eventKey: `loyalty:${rule.id}:${state.customer_id}:${state.updated_at}` });
    }
    for (const candidate of candidates.slice(0, 100)) {
      const { data: run } = await supabaseServer.from("crm_automation_runs").insert({ rule_id: rule.id, customer_id: candidate.id, event_key: candidate.eventKey, campaign_id: rule.campaign_id }).select("id").maybeSingle();
      if (!run) { skipped += 1; continue; }
      const result = await supabaseServer.rpc("enqueue_marketing_recipient_for_event", { p_campaign_id: rule.campaign_id, p_customer_id: candidate.id, p_public_base_url: publicBrandBaseUrl(rule.brand_id, request), p_event_key: candidate.eventKey });
      if (result.error) { await supabaseServer.from("crm_automation_runs").delete().eq("id", run.id); skipped += 1; continue; }
      const { data: outbox } = await supabaseServer.from("email_outbox").select("id").eq("event_key", candidate.eventKey).maybeSingle();
      if (outbox) await supabaseServer.from("crm_automation_runs").update({ outbox_id: outbox.id }).eq("id", run.id);
      if (result.data?.queued === true) queued += 1;
    }
  }
  const delivery = process.env.HANAMI_MARKETING_SENDING_ENABLED === "true" ? await dispatchOutboxBatch(50, { marketingEnabled: true }) : { sent: 0, disabled: true };
  return NextResponse.json({ date, rules: rules?.length || 0, queued, skipped, delivery }, { headers: { "Cache-Control": "no-store" } });
}
