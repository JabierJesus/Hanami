import Link from "next/link";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { getBrandConfig, resolveBrandFromHostname } from "@/lib/brand-config";

export default async function ContactPage() {
  const brandId = resolveBrandFromHostname((await headers()).get("host"));
  if (!brandId) notFound();
  const brand = getBrandConfig(brandId);
  const details = [["Correo", brand.contact.email], ["Teléfono", brand.contact.phone], ["Dirección", brand.contact.address], ["Horario", brand.contact.hours]] as const;
  return <main className="min-h-screen px-5 py-10 sm:px-8" style={{ backgroundColor: brand.theme.background, color: brand.theme.text }}><div className="mx-auto max-w-3xl"><Link href="/" className="text-sm font-semibold">← {brand.displayName}</Link><p className="mt-16 text-xs font-semibold uppercase tracking-[0.3em]" style={{ color: brand.theme.accent }}>{brand.shortLabel}</p><h1 className="mt-3 text-5xl font-bold">Contacto</h1><p className="mt-5 max-w-xl leading-7 opacity-70">Encuentra aquí los canales de atención de {brand.displayName}.</p><div className="mt-8 divide-y rounded-2xl border bg-white/70" style={{ borderColor: `${brand.theme.primary}1a` }}>{details.map(([label, value]) => <div key={label} className="flex flex-col gap-1 px-5 py-4 sm:flex-row sm:justify-between"><span className="text-sm font-semibold">{label}</span><span className="text-sm opacity-70">{value || "Información por confirmar"}</span></div>)}{brand.social.instagram && <div className="flex justify-between px-5 py-4 text-sm"><span className="font-semibold">Instagram</span><a className="underline" href={brand.social.instagram} target="_blank" rel="noreferrer">Visitar perfil</a></div>}</div><div className="mt-8 flex flex-wrap gap-3"><Link href="/como-llegar" className="rounded-full px-5 py-3 font-semibold text-white" style={{ backgroundColor: brand.theme.primary }}>Cómo llegar</Link><Link href="/por-mayor" className="rounded-full border px-5 py-3 font-semibold" style={{ borderColor: brand.theme.primary }}>Consulta mayorista</Link></div></div></main>;
}
