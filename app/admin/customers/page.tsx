"use client";

import { useState, type FormEvent } from "react";

type Customer = { id: string; name: string; phone: string | null; email: string | null; birthday?: string | null; marketing_consent?: boolean };
type CustomerOrder = { id: string; order_number: number; total: number; status: string; created_at: string };
const money = (value: number) => new Intl.NumberFormat("es-CL", { style: "currency", currency: "CLP", maximumFractionDigits: 0 }).format(value);

export default function CustomersPage() {
  const [search, setSearch] = useState("");
  const [customers, setCustomers] = useState<Customer[]>([]);
  const [selected, setSelected] = useState<Customer | null>(null);
  const [history, setHistory] = useState<CustomerOrder[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState("");
  const [loading, setLoading] = useState(false);
  const [searched, setSearched] = useState(false);
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (loading || !search.trim()) return;
    setLoading(true);
    setError("");
    setCustomers([]);
    setSelected(null);
    setHistory([]);
    try {
      const response = await fetch(`/api/admin/customers?search=${encodeURIComponent(search.trim())}`, { cache: "no-store" });
      if (!response.ok) throw new Error(response.status === 401 ? "Tu sesión no permite consultar clientes. Inicia sesión nuevamente." : "No se pudieron consultar los clientes. Intenta nuevamente.");
      const data = await response.json();
      setCustomers(data.customers);
      setSearched(true);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "No se pudieron consultar los clientes.");
    } finally {
      setLoading(false);
    }
  }

  async function selectCustomer(customer: Customer) {
    setSelected(customer);
    setHistoryLoading(true);
    try {
      const response = await fetch(`/api/admin/customers?customerId=${encodeURIComponent(customer.id)}`, { cache: "no-store" });
      if (!response.ok) throw new Error("No se pudo cargar el historial.");
      setHistory((await response.json()).orders || []);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "No se pudo cargar el historial.");
    } finally {
      setHistoryLoading(false);
    }
  }

  async function saveProfile(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selected || saving) return;
    const form = new FormData(event.currentTarget);
    setSaving(true); setSaved(""); setError("");
    try {
      const response = await fetch("/api/admin/customers", { method: "PATCH", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ id: selected.id, name: form.get("profileName"), phone: form.get("profilePhone") || null, email: form.get("profileEmail") || null, birthday: form.get("profileBirthday") || null, marketingConsent: form.get("profileConsent") === "on" }) });
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "No se pudo guardar el perfil.");
      setSelected(data.customer); setCustomers(current => current.map(customer => customer.id === data.customer.id ? data.customer : customer)); setSaved("Perfil actualizado.");
    } catch (cause) { setError(cause instanceof Error ? cause.message : "No se pudo guardar el perfil."); } finally { setSaving(false); }
  }

  return <main className="mx-auto max-w-5xl px-4 py-8 sm:px-6">
    <h1 className="text-3xl font-bold">Clientes</h1>
    <p className="mt-2 text-zinc-400">Consulta los datos de contacto registrados. Se muestran hasta 20 coincidencias.</p>
    <form onSubmit={submit} className="my-6 flex flex-col gap-3 sm:flex-row sm:items-end">
      <div className="flex-1"><label htmlFor="customer-search" className="mb-2 block text-sm">Nombre o teléfono</label><input id="customer-search" value={search} onChange={event => setSearch(event.target.value)} maxLength={100} required disabled={loading} className="w-full rounded-xl border border-zinc-700 bg-zinc-900 px-4 py-3" /></div>
      <button disabled={loading || !search.trim()} className="rounded-xl bg-white px-6 py-3 font-semibold text-zinc-950 disabled:opacity-50">{loading ? "Buscando…" : "Buscar"}</button>
    </form>
    {error && <p role="alert" className="mb-4 rounded-xl border border-red-800 p-4 text-red-200">{error}</p>}
    <div aria-live="polite" aria-busy={loading}>
      {!loading && !error && customers.length === 0 && <p className="rounded-xl border border-zinc-800 p-6 text-zinc-400">{searched ? "No encontramos clientes. Prueba con otro nombre o teléfono." : "Busca un cliente para consultar su información."}</p>}
      <ul className="grid gap-4 sm:grid-cols-2">{customers.map(customer => <li key={customer.id} className={`min-w-0 rounded-xl border bg-zinc-900 p-5 ${selected?.id === customer.id ? "border-white" : "border-zinc-800"}`}><button onClick={() => selectCustomer(customer)} className="w-full text-left"><h2 className="break-words text-lg font-semibold">{customer.name}</h2><dl className="mt-3 space-y-2 text-sm"><div><dt className="text-zinc-400">Teléfono</dt><dd className="break-words">{customer.phone || "No registrado"}</dd></div><div><dt className="text-zinc-400">Correo electrónico</dt><dd className="break-words">{customer.email || "No registrado"}</dd></div></dl><span className="mt-4 inline-block text-sm font-semibold text-zinc-300">Ver historial →</span></button></li>)}</ul>
      {selected && <section className="mt-8 rounded-xl border border-zinc-800 bg-zinc-900 p-5"><h2 className="text-xl font-semibold">Perfil de {selected.name}</h2><form onSubmit={saveProfile} className="mt-4 grid gap-3 sm:grid-cols-2"><input name="profileName" required defaultValue={selected.name} aria-label="Nombre" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><input name="profilePhone" defaultValue={selected.phone || ""} aria-label="Teléfono" placeholder="Teléfono" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><input name="profileEmail" type="email" defaultValue={selected.email || ""} aria-label="Correo" placeholder="Correo" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><input name="profileBirthday" type="date" defaultValue={selected.birthday || ""} aria-label="Cumpleaños" className="rounded-xl border border-zinc-700 bg-zinc-950 px-3 py-2" /><label className="flex items-center gap-2 text-sm text-zinc-300 sm:col-span-2"><input name="profileConsent" type="checkbox" defaultChecked={selected.marketing_consent === true} /> Acepta recibir promociones y novedades</label><button disabled={saving} className="w-fit rounded-xl bg-white px-4 py-2 font-semibold text-zinc-950 disabled:opacity-50">{saving ? "Guardando…" : "Guardar perfil"}</button>{saved && <p role="status" className="text-sm text-emerald-300">{saved}</p>}</form><h3 className="mt-8 text-lg font-semibold">Historial de compras</h3>{historyLoading ? <p className="mt-4 text-zinc-400">Cargando historial…</p> : history.length ? <div className="mt-4 divide-y divide-zinc-800">{history.map(order => <div key={order.id} className="flex flex-col gap-1 py-3 text-sm sm:flex-row sm:items-center sm:justify-between"><span>Pedido #{order.order_number} · {new Date(order.created_at).toLocaleDateString("es-CL")}</span><span className="text-zinc-300">{money(order.total)} · {order.status}</span></div>)}</div> : <p className="mt-4 text-zinc-400">Este cliente aún no tiene pedidos.</p>}</section>}
    </div>
  </main>;
}
