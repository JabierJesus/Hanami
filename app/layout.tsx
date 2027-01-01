import type { Metadata } from "next";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { Noto_Sans_JP, Noto_Serif_JP } from "next/font/google";
import "./globals.css";
import CartButton from "@/components/CartButton";
import { CartProvider } from "@/components/CartProvider";
import { getBrandConfig, resolveBrandFromHostname } from "@/lib/brand-config";

const notoSansJP = Noto_Sans_JP({ variable: "--font-noto-sans-jp", subsets: ["latin"] });
const notoSerifJP = Noto_Serif_JP({ variable: "--font-noto-serif-jp", subsets: ["latin"] });

export async function generateMetadata(): Promise<Metadata> {
  const requestHeaders = await headers();
  const brandId = resolveBrandFromHostname(requestHeaders.get("host")) ?? "hanami";
  const brand = getBrandConfig(brandId);
  return { title: brand.seo.title, description: brand.seo.description };
}

export default async function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  const requestHeaders = await headers();
  const brandId = resolveBrandFromHostname(requestHeaders.get("host"));
  if (!brandId) notFound();

  return (
    <html lang="es">
      <body className={`${notoSansJP.variable} ${notoSerifJP.variable}`}>
        <CartProvider brandId={brandId}>
          {children}
          <CartButton />
        </CartProvider>
      </body>
    </html>
  );
}
