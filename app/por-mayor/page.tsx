"use client";

import Link from "next/link";
import { FormEvent, useState } from "react";
import { useCart } from "@/components/CartProvider";

const inquiryTypes = [
  ["cafeteria", "Cafetería"],
  ["restaurante", "Restaurante"],
  ["reventa", "Reventa"],
  ["evento_corporativo", "Evento corporativo"],
  ["evento_particular", "Evento particular"],
  ["otro", "Otro"],
] as const;
const products = ["Mochis", "Taiyakis", "Onigiris", "Dorayakis", "Helados", "Mote con huesillos", "Otros"];

const inputClass = "w-full rounded-xl border border-[#3A211B]/15 bg-white px-4 py-3 text-sm outline-none transition focus:border-[#C96F8D] focus:ring-2 focus:ring-[#E8A0B8]/30";
const labelClass = "mb-2 block text-sm font-semibold text-[#3A211B]";

export default function WholesalePage() {
  const { brand } = useCart();
  const [selectedProducts, setSelectedProducts] = useState<string[]>([]);
  const [loading, setLoading] = useState(false);
  const [success, setSuccess] = useState(false);
  const [error, setError] = useState("");

  function toggleProduct(product: string) {
    setSelectedProducts((current) => current.includes(product)
      ? current.filter((item) => item !== product)
      : [...current, product]);
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (loading) return;
    setLoading(true);
    setSuccess(false);
    setError("");
    const form = new FormData(event.currentTarget);
    try {
      const response = await fetch("/api/wholesale/inquiries", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          name: form.get("name"),
          email: form.get("email"),
          phone: form.get("phone"),
          company: form.get("company"),
          inquiryType: form.get("inquiryType"),
          products: selectedProducts,
          quantity: form.get("quantity"),
          frequency: form.get("frequency"),
          estimatedDate: form.get("estimatedDate"),
          comuna: form.get("comuna"),
          comments: form.get("comments"),
          website: form.get("website"),
        }),
      });
      const result = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(result.error || "No se pudo enviar la consulta.");
      event.currentTarget.reset();
      setSelectedProducts([]);
      setSuccess(true);
    } catch (submissionError) {
      setError(submissionError instanceof Error ? submissionError.message : "No se pudo enviar la consulta.");
    } finally {
      setLoading(false);
    }
  }

  return (
    <main className="min-h-screen bg-[#FFF8F2] px-5 py-8 text-[#2B1A16] sm:px-6">
      <div className="mx-auto max-w-5xl">
        <header className="flex items-center justify-between border-b border-[#3A211B]/10 pb-5">
          <Link href="/" aria-label="Volver al inicio">{brand.logo ? <img src={brand.logo} alt={brand.displayName} className="h-12 w-auto" /> : <span className="text-lg font-bold">{brand.displayName}</span>}</Link>
          <Link href="/menu" className="rounded-full border border-[#3A211B]/10 bg-white px-4 py-2 text-sm font-semibold">Ver menú →</Link>
        </header>
        <section className="py-14 text-center sm:py-20">
          <p className="text-xs font-semibold uppercase tracking-[0.3em] text-[#C96F8D]">{brand.displayName} para tu negocio</p>
          <h1 className="mx-auto mt-4 max-w-3xl text-4xl font-bold tracking-tight sm:text-6xl">Conversemos sobre tu pedido mayorista</h1>
          <p className="mx-auto mt-6 max-w-2xl text-base leading-7 text-[#3A211B]/65 sm:text-lg">Cuéntanos qué necesitas y nuestro equipo te contactará para revisar disponibilidad, cantidades y fechas.</p>
        </section>
        <form onSubmit={handleSubmit} className="rounded-[2rem] border border-[#E8A0B8]/35 bg-white p-6 shadow-sm sm:p-10">
          <div className="grid gap-5 sm:grid-cols-2">
            <div><label htmlFor="name" className={labelClass}>Nombre *</label><input id="name" name="name" required maxLength={100} className={inputClass} /></div>
            <div><label htmlFor="email" className={labelClass}>Correo electrónico *</label><input id="email" name="email" type="email" required maxLength={254} className={inputClass} /></div>
            <div><label htmlFor="phone" className={labelClass}>Teléfono / WhatsApp *</label><input id="phone" name="phone" type="tel" required maxLength={30} className={inputClass} /></div>
            <div><label htmlFor="company" className={labelClass}>Empresa <span className="font-normal text-[#3A211B]/45">(opcional)</span></label><input id="company" name="company" maxLength={150} className={inputClass} /></div>
            <div><label htmlFor="inquiryType" className={labelClass}>Tipo de consulta *</label><select id="inquiryType" name="inquiryType" required defaultValue="" className={inputClass}><option value="" disabled>Selecciona una opción</option>{inquiryTypes.map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></div>
            <div><label htmlFor="quantity" className={labelClass}>Cantidades aproximadas *</label><input id="quantity" name="quantity" required maxLength={100} placeholder="Ej: 100 unidades al mes" className={inputClass} /></div>
          </div>
          <fieldset className="mt-7"><legend className={labelClass}>Productos de interés *</legend><div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{products.map((product) => <label key={product} className="flex items-center gap-3 rounded-xl border border-[#3A211B]/10 px-4 py-3 text-sm"><input type="checkbox" checked={selectedProducts.includes(product)} onChange={() => toggleProduct(product)} className="h-4 w-4 accent-[#C96F8D]" />{product}</label>)}</div></fieldset>
          <div className="mt-7 grid gap-5 sm:grid-cols-2"><div><label htmlFor="frequency" className={labelClass}>Frecuencia de compra *</label><select id="frequency" name="frequency" required defaultValue="" className={inputClass}><option value="" disabled>Selecciona una opción</option><option>Una vez</option><option>Semanal</option><option>Quincenal</option><option>Mensual</option><option>Aún no lo sé</option></select></div><div><label htmlFor="estimatedDate" className={labelClass}>Fecha estimada <span className="font-normal text-[#3A211B]/45">(opcional)</span></label><input id="estimatedDate" name="estimatedDate" type="date" className={inputClass} /></div><div><label htmlFor="comuna" className={labelClass}>Comuna *</label><input id="comuna" name="comuna" required maxLength={100} className={inputClass} /></div></div>
          <div className="mt-5"><label htmlFor="comments" className={labelClass}>Comentarios adicionales <span className="font-normal text-[#3A211B]/45">(opcional)</span></label><textarea id="comments" name="comments" rows={5} maxLength={2000} className={`${inputClass} resize-y`} /></div>
          <div aria-hidden="true" className="absolute -left-[9999px] h-px w-px overflow-hidden"><label htmlFor="website">Website</label><input id="website" name="website" tabIndex={-1} autoComplete="off" /></div>
          {error && <div role="alert" className="mt-5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}
          {success && <div role="status" className="mt-5 rounded-xl border border-green-200 bg-green-50 px-4 py-3 text-sm text-green-700">Recibimos tu consulta. Te contactaremos pronto.</div>}
          <p className="mt-6 text-xs leading-5 text-[#3A211B]/55">Al enviar este formulario, autorizas a {brand.displayName} a usar estos datos para responder tu consulta mayorista. Revisa nuestra <Link href="/privacidad" className="underline">política de privacidad</Link>.</p>
          <button type="submit" disabled={loading} className="mt-6 w-full rounded-full bg-[#3A211B] px-6 py-3.5 text-sm font-bold text-[#FFF8F2] transition hover:bg-[#513027] disabled:cursor-not-allowed disabled:opacity-50">{loading ? "Enviando..." : "Enviar consulta"}</button>
        </form>
        <footer className="py-12 text-center text-xs text-[#3A211B]/40">{brand.displayName} · Hecho con cariño 🌸</footer>
      </div>
    </main>
  );
}
