export type BrandId = "hanami" | "mirador";

export type BrandLocation = {
  id: string;
  name: string;
};

export type BrandConfig = {
  id: BrandId;
  shortLabel: string;
  displayName: string;
  logo: string | null;
  theme: {
    primary: string;
    accent: string;
    background: string;
    text: string;
  };
  allowedHostnames: readonly string[];
  previewHostPrefixes: readonly string[];
  navigation: readonly string[];
  contact: {
    email: string | null;
    phone: string | null;
    address: string | null;
    hours: string | null;
  };
  contactLegacy?: {
    email: string | null;
    phone: string | null;
    address: string | null;
  };
  social: {
    instagram: string | null;
  };
  seo: {
    title: string;
    description: string;
  };
}

export const BRAND_IDS = ["hanami", "mirador"] as const satisfies readonly BrandId[];

const brandConfigs: Record<BrandId, BrandConfig> = {
  hanami: {
    id: "hanami",
    shortLabel: "HANAMI",
    displayName: "Hanami",
    logo: "/images/hanami-logo.jpg?v=2",
    theme: {
      primary: "#3A211B",
      accent: "#E8A0B8",
      background: "#FFF8F2",
      text: "#2B1A16",
    },
    allowedHostnames: ["hanami.cl", "www.hanami.cl", "hanami-staging-javier-22f3.vercel.app", "hanami.localhost"],
    previewHostPrefixes: ["hanami-staging-"],
    navigation: ["/", "/menu", "/nosotros", "/como-llegar", "/pedido", "/fidelidad", "/por-mayor"],
    contact: {
      email: null,
      phone: null,
      address: null,
      hours: null,
    },
    social: {
      instagram: "https://www.instagram.com/hanami.heladeria/",
    },
    seo: {
      title: "Hanami | Mochis, taiyakis y más",
      description: "Mochis, taiyakis, onigiris y más. Compra para retirar en Hanami.",
    },
  },
  mirador: {
    id: "mirador",
    shortLabel: "MIRADOR",
    displayName: "Mote con Huesillo Mirador",
    logo: null,
    // Temporary neutral theme until the Mirador brand guide and assets are supplied.
    theme: {
      primary: "#3A211B",
      accent: "#D7A95B",
      background: "#FFF9EE",
      text: "#2B2118",
    },
    allowedHostnames: ["moteconhuesillomirador.cl", "www.moteconhuesillomirador.cl", "mirador.localhost"],
    previewHostPrefixes: ["mirador-staging-"],
    navigation: ["/", "/menu", "/nosotros", "/como-llegar", "/pedido", "/fidelidad", "/por-mayor"],
    contactLegacy: {
      email: null,
      phone: null,
      address: "Vicuña Mackenna Oriente 6.420, local 3, La Florida, Santiago",
    },
    contact: {
      email: null,
      phone: null,
      address: "Vicuña Mackenna Oriente 6.420, local 3, La Florida, Santiago",
      hours: null,
    },
    social: {
      instagram: null,
    },
    seo: {
      title: "Mote con Huesillo Mirador",
      description: "Mote con huesillo y productos Hanami para retirar en Mirador.",
    },
  },
};

const productionLocations: readonly BrandLocation[] = [
  { id: "4fab6b19-afd1-4b8d-824a-3dacdfd7e7a3", name: "Vivo Imperio" },
  { id: "331ce436-a291-4ba1-83a4-851f62c44a28", name: "Mirador" },
];

const stagingLocations: readonly BrandLocation[] = [
  { id: "10000000-0000-1000-8000-000000000001", name: "Staging Centro" },
  { id: "10000000-0000-1000-8000-000000000002", name: "Staging Norte" },
];

function isLocalStaging() {
  return process.env.NEXT_PUBLIC_HANAMI_LOCAL_STAGING === "true";
}

export function getBrandConfig(brandId: BrandId): BrandConfig {
  return brandConfigs[brandId];
}

export function getBrandLocations(brandId: BrandId, localStaging = isLocalStaging()): readonly BrandLocation[] {
  const locations = localStaging ? stagingLocations : productionLocations;
  return brandId === "mirador" ? locations.slice(-1) : locations;
}

function normalizeHostname(host: string): string {
  return host.trim().toLowerCase().replace(/\.$/, "").split(":")[0];
}

export function resolveBrandFromHostname(host: string | null | undefined): BrandId | null {
  if (!host) return null;
  const hostname = normalizeHostname(host);

  for (const brand of BRAND_IDS) {
    const config = brandConfigs[brand];
    if (config.allowedHostnames.includes(hostname)) return brand;
    if (config.previewHostPrefixes.some((prefix) =>
      hostname.startsWith(prefix) && hostname.endsWith("-javier-22f3.vercel.app"))) {
      return brand;
    }
  }

  if (hostname === "localhost" || hostname === "127.0.0.1") return "hanami";
  return null;
}

export function resolveBrandFromRequest(request: Request): BrandId | null {
  return resolveBrandFromHostname(request.headers.get("host"));
}

export function getTrustedOriginForRequest(request: Request, brandId: BrandId): string | null {
  const hostHeader = request.headers.get("host");
  if (!hostHeader || resolveBrandFromHostname(hostHeader) !== brandId) return null;
  const host = hostHeader.trim().toLowerCase().replace(/\.$/, "");
  const local = /^(localhost|127\.0\.0\.1)(:\d+)?$/.test(host);
  return `${local ? "http" : "https"}://${host}`;
}

export function isEligiblePickupLocation(brandId: BrandId, locationId: string): boolean {
  return getBrandLocations(brandId).some((location) => location.id === locationId);
}
