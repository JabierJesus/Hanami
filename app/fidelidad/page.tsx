"use client";

import { FormEvent, useEffect, useState, useSyncExternalStore } from "react";
import { getBrandConfig, resolveBrandFromHostname, type BrandId } from "@/lib/brand-config";

type LoyaltyCard = { customerName: string; brandId: BrandId; qualifyingCount: number; rewardsAvailable: number; program: { name: string; qualifying_purchases: number; reward_description: string; reward_product_id: string | null; active: boolean } | null };

function subscribeToHash(callback: () => void) {
  window.addEventListener("hashchange", callback);
  return () => window.removeEventListener("hashchange", callback);
}

function readToken() {
  return new URLSearchParams(window.location.hash.slice(1)).get("token") || "";
}

export default function LoyaltyPage() {
  const brandId = useSyncExternalStore(() => () => undefined, () => resolveBrandFromHostname(window.location.hostname) || "hanami", () => "hanami") as BrandId;
  const token = useSyncExternalStore(subscribeToHash, readToken, () => "");
  const brand = getBrandConfig(brandId);
  const [email, setEmail] = useState("");
  const [message, setMessage] = useState("");
  const [loading, setLoading] = useState(false);
  const [card, setCard] = useState<LoyaltyCard | null>(null);
  const [cardError, setCardError] = useState("");

  useEffect(() => {
    if (!token) return;
    fetch(`/api/loyalty/card?token=${encodeURIComponent(token)}`, { cache: "no-store" })
      .then(async (response) => {
        const data = await response.json().catch(() => ({}));
        if (!response.ok) throw new Error(data.error || "El enlace ya no está disponible.");
        setCard(data.card);
      })
      .catch((error: unknown) => setCardError(error instanceof Error ? error.message : "El enlace ya no está disponible."));
  }, [token]);

  async function requestAccess(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setLoading(true); setMessage("");
    try {
      const response = await fetch("/api/loyalty/access", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ email, brandId }) });
      const data = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(data.error || "No se pudo solicitar el acceso.");
      setMessage(data.message);
      setEmail("");
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "No se pudo solicitar el acceso.");
    } finally { setLoading(false); }
  }

  return <main className="min-h-screen px-5 py-12" style={{ background: brand.theme.background, color: brand.theme.text }}><section className="mx-auto max-w-xl rounded-3xl bg-white p-7 shadow-sm sm:p-10"><p className="text-sm font-semibold uppercase tracking-widest" style={{ color: brand.theme.accent }}>{brand.displayName}</p><h1 className="mt-3 text-3xl font-bold">Tarjeta de fidelización</h1>{card ? <div className="mt-8 space-y-5"><div className="rounded-2xl p-5" style={{ background: brand.theme.background }}><p className="text-sm opacity-70">Cliente</p><p className="mt-1 text-xl font-semibold">{card.customerName}</p><p className="mt-5 text-sm opacity-70">Progreso</p><p className="mt-1 text-2xl font-bold">{card.qualifyingCount} / {card.program?.qualifying_purchases || 0}</p><div className="mt-3 h-3 overflow-hidden rounded-full bg-black/10"><div className="h-full rounded-full" style={{ width: `${card.program?.qualifying_purchases ? Math.min(100, card.qualifyingCount / card.program.qualifying_purchases * 100) : 0}%`, background: brand.theme.accent }} /></div></div><p className="text-sm">Recompensas disponibles: <strong>{card.rewardsAvailable}</strong></p>{card.program && <p className="text-sm opacity-75">{card.program.reward_description}</p>}<p className="text-xs opacity-60">Este enlace es privado y vence en 15 minutos.</p></div> : <><p className="mt-4 leading-7 opacity-75">Solicita un enlace seguro por correo para consultar tu progreso y recompensas. La fidelización es independiente del consentimiento de marketing.</p><form onSubmit={requestAccess} className="mt-7 space-y-4"><label className="block text-sm font-medium">Correo electrónico<input type="email" required maxLength={254} value={email} onChange={(event) => setEmail(event.target.value)} className="mt-2 w-full rounded-xl border border-black/15 px-4 py-3 outline-none" placeholder="tu@email.com" /></label><button disabled={loading} className="w-full rounded-xl px-4 py-3 font-semibold text-white disabled:opacity-50" style={{ background: brand.theme.primary }}>{loading ? "Enviando..." : "Enviar enlace seguro"}</button></form>{message && <p role="status" className="mt-4 rounded-xl bg-black/5 p-4 text-sm">{message}</p>}</>}{cardError && <p role="alert" className="mt-6 rounded-xl bg-red-50 p-4 text-sm text-red-700">{cardError}</p>}</section></main>;
}
