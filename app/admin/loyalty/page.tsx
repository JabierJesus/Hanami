"use client";

import { useEffect, useState } from "react";

type Program = { id?: string; name: string; qualifying_purchases: number; qualifying_amount: number; reward_description: string; reward_product_id?: string | null; active: boolean };
type State = { customer_id: string; qualifying_count: number; rewards_available: number; customers?: { name: string; phone: string } | null };

const defaultProgram: Program = { name: "Programa de fidelizacion", qualifying_purchases: 5, qualifying_amount: 0, reward_description: "Recompensa por completar el ciclo", reward_product_id: "", active: false };

export default function LoyaltyPage() {
  const [program, setProgram] = useState<Program>(defaultProgram);
  const [states, setStates] = useState<State[]>([]);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState("");
  async function load() {
    const response = await fetch("/api/admin/loyalty", { cache: "no-store" });
    if (!response.ok) { setError("No se pudo cargar fidelizacion."); return; }
    const data = await response.json();
    if (data.program) setProgram({ ...defaultProgram, ...data.program });
    setStates(data.customers || []);
  }
  useEffect(() => { const timer = window.setTimeout(() => { void load(); }, 0); return () => window.clearTimeout(timer); }, []);
  async function save(event: React.FormEvent) {
    event.preventDefault();
    setError("");
    const response = await fetch("/api/admin/loyalty", { method: "PATCH", headers: { "Content-Type": "application/json" }, body: JSON.stringify(program) });
    if (!response.ok) setError((await response.json()).error || "No se pudo guardar el programa.");
    else { setSaved("Configuracion guardada."); await load(); }
  }
  async function redeem(customerId: string) {
    const response = await fetch("/api/admin/loyalty", { method: "POST", headers: { "Content-Type": "application/json", "Idempotency-Key": crypto.randomUUID() }, body: JSON.stringify({ customerId }) });
    if (!response.ok) setError("No hay una recompensa disponible."); else await load();
  }
  return <main className="mx-auto max-w-5xl px-4 py-8 sm:px-6"><h1 className="text-3xl font-bold">Fidelizacion</h1><p className="mt-2 text-zinc-400">Configura el programa sin activarlo por defecto. La participacion es independiente del consentimiento de marketing.</p><form onSubmit={save} className="mt-6 grid gap-3 rounded-2xl border border-zinc-800 bg-zinc-900 p-5 sm:grid-cols-2"><input value={program.name} onChange={e => setProgram({ ...program, name: e.target.value })} aria-label="Nombre" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><input type="number" min="1" value={program.qualifying_purchases} onChange={e => setProgram({ ...program, qualifying_purchases: Number(e.target.value) })} aria-label="Compras requeridas" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><input type="number" min="0" value={program.qualifying_amount} onChange={e => setProgram({ ...program, qualifying_amount: Number(e.target.value) })} aria-label="Monto minimo CLP" placeholder="Monto minimo CLP (0 = cualquier compra)" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><input value={program.reward_product_id || ""} onChange={e => setProgram({ ...program, reward_product_id: e.target.value })} aria-label="ID producto recompensa" placeholder="ID producto de recompensa (opcional)" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><input value={program.reward_description} onChange={e => setProgram({ ...program, reward_description: e.target.value })} aria-label="Recompensa" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><label className="flex items-center gap-2"><input type="checkbox" checked={program.active} onChange={e => setProgram({ ...program, active: e.target.checked })} /> Programa activo</label><button className="w-fit rounded-xl bg-white px-4 py-2 font-semibold text-zinc-950">Guardar configuracion</button>{saved && <span className="text-emerald-300">{saved}</span>}</form>{error && <p role="alert" className="mt-4 rounded-xl border border-red-800 p-4 text-red-200">{error}</p>}<div className="mt-6 overflow-x-auto rounded-2xl border border-zinc-800"><table className="min-w-full text-left text-sm"><thead className="bg-zinc-900 text-zinc-400"><tr><th className="px-4 py-3">Cliente</th><th className="px-4 py-3">Progreso</th><th className="px-4 py-3">Recompensas</th><th className="px-4 py-3">Accion</th></tr></thead><tbody>{states.map(state => <tr key={state.customer_id} className="border-t border-zinc-800"><td className="px-4 py-3">{state.customers?.name || state.customer_id}</td><td className="px-4 py-3">{state.qualifying_count} / {program.qualifying_purchases}</td><td className="px-4 py-3">{state.rewards_available}</td><td className="px-4 py-3"><button disabled={!state.rewards_available} onClick={() => redeem(state.customer_id)} className="rounded-lg border border-zinc-700 px-3 py-2 disabled:opacity-40">Canjear</button></td></tr>)}</tbody></table>{!states.length && <p className="p-5 text-zinc-500">No hay clientes con progreso todavia.</p>}</div></main>;
}
