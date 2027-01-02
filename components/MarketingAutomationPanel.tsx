"use client";

import { useEffect, useState } from "react";

type Rule = { id: string; brand_id: string; name: string; trigger_type: string; campaign_id: string; config: Record<string, unknown>; active: boolean; marketing_campaigns?: { name?: string } | Array<{ name?: string }> | null };
type Campaign = { id: string; name: string; brandId: string };

export default function MarketingAutomationPanel({ campaigns }: { campaigns: Campaign[] }) {
  const [rules, setRules] = useState<Rule[]>([]);
  const [form, setForm] = useState({ brandId: "hanami", name: "", triggerType: "birthday", campaignId: "", days: "30", minimumSpend: "50000" });
  const [error, setError] = useState("");
  async function load() { const response = await fetch("/api/admin/marketing/automations", { cache: "no-store" }); const data = await response.json(); if (response.ok) setRules(data.rules || []); }
  useEffect(() => {
    let cancelled = false;
    fetch("/api/admin/marketing/automations", { cache: "no-store" })
      .then(async (response) => ({ response, data: await response.json() }))
      .then(({ response, data }) => { if (!cancelled && response.ok) setRules(data.rules || []); })
      .catch(() => undefined);
    return () => { cancelled = true; };
  }, []);
  async function create() {
    setError("");
    const config = form.triggerType === "inactivity" ? { days: Number(form.days) } : form.triggerType === "vip_spend" ? { minimumSpend: Number(form.minimumSpend) } : {};
    const response = await fetch("/api/admin/marketing/automations", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ brandId: form.brandId, name: form.name, triggerType: form.triggerType, campaignId: form.campaignId, config, active: false }) });
    const data = await response.json(); if (!response.ok) { setError(data.error || "No se pudo crear la automatización"); return; } setForm((current) => ({ ...current, name: "" })); await load();
  }
  async function toggle(rule: Rule) { await fetch("/api/admin/marketing/automations", { method: "PATCH", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ id: rule.id, active: !rule.active }) }); await load(); }
  return <section className="mt-8 rounded-2xl border border-zinc-800 bg-zinc-900 p-5"><h2 className="text-xl font-semibold">Automatizaciones</h2><p className="mt-2 text-sm text-zinc-400">Se ejecutan mediante el endpoint protegido de mantenimiento. Permanecen desactivadas hasta que se configure un secreto operativo y el envío.</p><div className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4"><input value={form.name} onChange={(event) => setForm({ ...form, name: event.target.value })} placeholder="Nombre" className="rounded-lg border border-zinc-700 bg-zinc-950 px-3 py-2" /><select value={form.brandId} onChange={(event) => setForm({ ...form, brandId: event.target.value })} className="rounded-lg border border-zinc-700 bg-zinc-950 px-3 py-2"><option value="hanami">Hanami</option><option value="mirador">Mirador</option></select><select value={form.triggerType} onChange={(event) => setForm({ ...form, triggerType: event.target.value })} className="rounded-lg border border-zinc-700 bg-zinc-950 px-3 py-2"><option value="birthday">Cumpleaños</option><option value="first_purchase">Primera compra</option><option value="inactivity">Inactividad</option><option value="vip_spend">Gasto VIP</option><option value="loyalty_milestone">Hito de fidelización</option></select><select value={form.campaignId} onChange={(event) => setForm({ ...form, campaignId: event.target.value })} className="rounded-lg border border-zinc-700 bg-zinc-950 px-3 py-2"><option value="">Campaña…</option>{campaigns.filter((campaign) => campaign.brandId === form.brandId).map((campaign) => <option key={campaign.id} value={campaign.id}>{campaign.name}</option>)}</select></div>{(form.triggerType === "inactivity" || form.triggerType === "vip_spend") && <div className="mt-3 grid gap-3 sm:grid-cols-2">{form.triggerType === "inactivity" && <input type="number" value={form.days} onChange={(event) => setForm({ ...form, days: event.target.value })} placeholder="Días de inactividad" className="rounded-lg border border-zinc-700 bg-zinc-950 px-3 py-2" />}{form.triggerType === "vip_spend" && <input type="number" value={form.minimumSpend} onChange={(event) => setForm({ ...form, minimumSpend: event.target.value })} placeholder="Gasto mínimo CLP" className="rounded-lg border border-zinc-700 bg-zinc-950 px-3 py-2" />}</div>}{error && <p role="alert" className="mt-3 text-sm text-red-300">{error}</p>}<button onClick={create} disabled={!form.name || !form.campaignId} className="mt-4 rounded-lg bg-white px-4 py-2 text-sm font-semibold text-zinc-950 disabled:opacity-40">Crear regla desactivada</button><div className="mt-5 space-y-2">{rules.map((rule) => <div key={rule.id} className="flex flex-col gap-2 rounded-lg border border-zinc-800 p-3 text-sm sm:flex-row sm:items-center sm:justify-between"><span>{rule.name} · {rule.trigger_type} · {rule.active ? "Activa" : "Inactiva"}</span><button onClick={() => toggle(rule)} className="rounded-lg border border-zinc-700 px-3 py-1.5">{rule.active ? "Desactivar" : "Activar"}</button></div>)}</div></section>;
}
