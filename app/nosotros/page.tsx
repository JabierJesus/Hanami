import Link from "next/link";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { getBrandConfig, resolveBrandFromHostname } from "@/lib/brand-config";

export default async function Nosotros() {
  const brandId = resolveBrandFromHostname((await headers()).get("host"));
  if (!brandId) notFound();
  const brand = getBrandConfig(brandId);

  return (
    <main className="min-h-screen bg-[#FFF8F2] px-5 py-12 text-[#2B1A16] sm:px-8">
      <div className="mx-auto max-w-3xl">
        <Link href="/" className="text-sm font-semibold">← {brand.displayName}</Link>
        <p className="mt-16 text-xs font-semibold uppercase tracking-[0.3em] text-[#C96F8D]">{brand.shortLabel}</p>
        <h1 className="mt-3 text-5xl font-bold">Quiénes somos</h1>
        <p className="mt-6 text-lg leading-8 text-[#2B1A16]/65">Conoce la propuesta de {brand.displayName} y revisa nuestro menú para retirar en el local disponible.</p>
        <Link href="/menu" className="mt-8 inline-flex rounded-full bg-[#3A211B] px-6 py-3 font-semibold text-white">Ver menú</Link>
      </div>
    </main>
  );
}
