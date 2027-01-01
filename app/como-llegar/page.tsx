import Link from "next/link";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { getBrandConfig, getBrandLocations, resolveBrandFromHostname } from "@/lib/brand-config";

export default async function ComoLlegar() {
  const brandId = resolveBrandFromHostname((await headers()).get("host"));
  if (!brandId) notFound();
  const brand = getBrandConfig(brandId);
  const locations = getBrandLocations(brandId);

  return (
    <main className="min-h-screen bg-[#FFF8F2] px-5 py-12 text-[#2B1A16] sm:px-8">
      <div className="mx-auto max-w-3xl">
        <Link href="/" className="text-sm font-semibold">← {brand.displayName}</Link>
        <p className="mt-16 text-xs font-semibold uppercase tracking-[0.3em] text-[#C96F8D]">{brand.shortLabel}</p>
        <h1 className="mt-3 text-5xl font-bold">Cómo llegar</h1>
        {brand.contact.address && <p className="mt-6 text-lg">{brand.contact.address}</p>}
        <div className="mt-8 space-y-3">
          {locations.map((location) => <p key={location.id} className="rounded-2xl border border-[#3A211B]/10 bg-white px-5 py-4">Retiro en <strong>{location.name}</strong></p>)}
        </div>
        <Link href="/menu" className="mt-8 inline-flex rounded-full bg-[#3A211B] px-6 py-3 font-semibold text-white">Ver menú</Link>
      </div>
    </main>
  );
}
