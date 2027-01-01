"use client";

import { useEffect, useState } from "react";

type CaseItem = {
  id: string;
  order_id: string;
  case_type: string;
  status: string;
  priority: string;
  reason: string;
  attempt_count: number;
  created_at: string;
  payments?: { amount: number; status: string; provider_reference: string | null } | null;
  orders?: { order_number: number; payment_status: string; status: string } | null;
  payment_reconciliation_audit?: { action: string; actor: string; created_at: string }[];
};

export default function ReconciliationPage() {
  const [items, setItems] = useState<CaseItem[]>([]);
  const [error, setError] = useState("");

  async function load(): Promise<CaseItem[]> {
    const response = await fetch("/api/admin/reconciliation", { cache: "no-store" });
    if (!response.ok) throw new Error("No se pudo cargar la cola");
    return response.json();
  }

  async function resolve(item: CaseItem, status: "resolved" | "escalated") {
    const note = window.prompt("Nota de auditoría obligatoria:");
    if (!note?.trim()) return;
    const response = await fetch("/api/admin/reconciliation", {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ caseId: item.id, status, resolutionCode: status === "escalated" ? "manual_escalation" : "manual_review", note }),
    });
    if (!response.ok) {
      setError("No se pudo registrar la resolución.");
      return;
    }
    setItems(await load());
  }

  useEffect(() => {
    load().catch(() => setError("No se pudo cargar la cola de reconciliación."));
  }, []);

  return (
    <main className="min-h-screen bg-zinc-950 px-6 py-10">
      <div className="mx-auto max-w-6xl">
        <h1 className="text-3xl font-bold text-white">Reconciliación de pagos</h1>
        <p className="mt-2 text-sm text-zinc-400">Las acciones no aprueban pagos ni ejecutan reembolsos.</p>
        {error && <p className="mt-6 rounded-xl bg-red-950 p-4 text-red-300">{error}</p>}
        <div className="mt-8 overflow-x-auto rounded-2xl border border-zinc-800">
          <table className="min-w-full text-left text-sm">
            <thead className="bg-zinc-900 text-zinc-400"><tr>
              <th className="px-4 py-3">Pedido</th><th className="px-4 py-3">Tipo</th>
              <th className="px-4 py-3">Estado</th><th className="px-4 py-3">Prioridad</th>
              <th className="px-4 py-3">Antigüedad</th><th className="px-4 py-3">Motivo</th><th className="px-4 py-3">Acciones</th>
            </tr></thead>
            <tbody>
              {items.map((item) => <tr key={item.id} className="border-t border-zinc-800 text-zinc-200">
                <td className="px-4 py-3">#{item.orders?.order_number ?? "—"}</td>
                <td className="px-4 py-3">{item.case_type}</td><td className="px-4 py-3">{item.status}</td>
                <td className="px-4 py-3">{item.priority}</td>
                <td className="px-4 py-3">{new Date(item.created_at).toLocaleString("es-CL")}</td>
                <td className="max-w-md px-4 py-3">{item.reason}<div className="mt-1 text-xs text-zinc-500">Auditoría: {item.payment_reconciliation_audit?.length ?? 0} eventos</div></td>
                <td className="flex gap-2 px-4 py-3">
                  {(item.status === "open" || item.status === "claimed") && <>
                    <button onClick={() => resolve(item, "resolved")} className="rounded-lg bg-emerald-900 px-3 py-2 text-xs text-emerald-200">Resolver</button>
                    <button onClick={() => resolve(item, "escalated")} className="rounded-lg bg-amber-900 px-3 py-2 text-xs text-amber-200">Escalar</button>
                  </>}
                </td>
              </tr>)}
            </tbody>
          </table>
          {!items.length && <p className="p-6 text-zinc-500">No hay incidencias abiertas.</p>}
        </div>
      </div>
    </main>
  );
}
