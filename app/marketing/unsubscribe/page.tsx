"use client";

import { useSearchParams } from "next/navigation";
import { useEffect, useState } from "react";

export default function UnsubscribePage() {
  const params = useSearchParams();
  const token = params.get("token") || "";
  const [state, setState] = useState<"loading" | "done" | "error">("loading");
  const [message, setMessage] = useState("Procesando tu solicitud...");

  useEffect(() => {
    if (!token) return;
    fetch("/api/marketing/unsubscribe", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ token }),
    })
      .then(async (response) => {
        const data = await response.json().catch(() => ({}));
        if (!response.ok) throw new Error(data.error || "No se pudo procesar la baja.");
        setState("done");
        setMessage(data.message);
      })
      .catch((error: unknown) => {
        setState("error");
        setMessage(error instanceof Error ? error.message : "No se pudo procesar la baja.");
      });
  }, [token]);

  const displayState = token ? state : "error";
  const displayMessage = token ? message : "El enlace de baja no es válido.";
  return (
    <main className="min-h-screen bg-[#FFF8F2] px-5 py-16 text-[#2B1A16]">
      <section className="mx-auto max-w-lg rounded-3xl bg-white p-8 text-center shadow-sm">
        <h1 className="text-3xl font-bold">Preferencias de correo</h1>
        <p className={`mt-4 ${displayState === "error" ? "text-red-700" : "text-neutral-600"}`}>{displayMessage}</p>
        {displayState === "loading" && <div className="mx-auto mt-6 h-6 w-6 animate-spin rounded-full border-2 border-[#E8A0B8] border-t-transparent" aria-label="Cargando" />}
        {displayState === "done" && <p className="mt-6 text-sm text-emerald-700">Las comunicaciones transaccionales relacionadas con tus compras no se modifican.</p>}
      </section>
    </main>
  );
}
