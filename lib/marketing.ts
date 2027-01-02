import type { BrandId } from "@/lib/brand-config";

export const MARKETING_TEMPLATE_KEYS = [
  "birthday_coupon",
  "welcome_coupon",
  "winback",
  "loyalty_reward",
  "new_product",
  "promotional_newsletter",
] as const;

export type MarketingTemplateKey = (typeof MARKETING_TEMPLATE_KEYS)[number];
export type MarketingSegment = {
  customerIds?: string[];
  minPurchases?: number;
  minSpend?: number;
  inactiveDays?: number;
  birthdayMonth?: number;
};

export type CouponConfig = {
  type: "percentage" | "fixed" | "free_product";
  discountValue?: number;
  minimumPurchase?: number;
  maxDiscount?: number;
  freeProductId?: string;
  expiresAt?: string;
  locationId?: string;
  channel?: "online" | "pos" | "both";
};

export type CampaignInput = {
  brandId: BrandId;
  name: string;
  subject: string;
  templateKey?: MarketingTemplateKey;
  templateHtml?: string;
  templateText?: string;
  segment?: MarketingSegment;
  couponConfig?: CouponConfig | null;
  scheduledAt?: string | null;
  maxRecipients?: number;
  status?: "draft" | "scheduled";
};

const allowedTags = new Set([
  "a", "br", "div", "em", "h1", "h2", "h3", "hr", "li", "p", "strong", "table", "tbody", "td", "th", "thead", "tr", "ul",
]);

export function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (character) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  })[character] ?? character);
}

/** Allow a small email-safe HTML subset and remove active content/handlers. */
export function sanitizeMarketingHtml(input: string): string {
  let value = input
    .replace(/<!--[\s\S]*?-->/g, "")
    .replace(/<(script|style|iframe|object|embed|form|input|textarea|button|meta|link)[^>]*>[\s\S]*?<\/\1>/gi, "")
    .replace(/<(script|style|iframe|object|embed|form|input|textarea|button|meta|link)\b[^>]*\/?>(?:<\/\1>)?/gi, "");
  value = value.replace(/\s+(?:on[a-z]+|style|srcdoc)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)/gi, "");
  value = value.replace(/\s+(href)\s*=\s*(["'])\s*javascript:[\s\S]*?\2/gi, ' href="#"');
  value = value.replace(/<\/?([a-z0-9]+)(?:\s[^>]*)?>/gi, (match, tag: string) => {
    const normalized = tag.toLowerCase();
    if (allowedTags.has(normalized)) return match;
    return "";
  });
  return value.slice(0, 100_000);
}

function brandGreeting(brandName: string, templateKey: MarketingTemplateKey): string {
  const copy: Record<MarketingTemplateKey, string> = {
    birthday_coupon: "Que tengas un cumpleaños muy especial. Preparamos un beneficio para ti.",
    welcome_coupon: "Gracias por elegirnos. Este beneficio es una bienvenida a nuestra comunidad.",
    winback: "Hace un tiempo que no nos visitas y nos encantaría volver a recibirte.",
    loyalty_reward: "Tu fidelidad tiene recompensa. Revisa tu beneficio disponible.",
    new_product: "Tenemos novedades preparadas para ti.",
    promotional_newsletter: "Conoce las novedades y promociones disponibles para nuestra comunidad.",
  };
  return `<p>${escapeHtml(copy[templateKey])}</p><p>Equipo ${escapeHtml(brandName)}</p>`;
}

export function defaultCampaignTemplate(brandName: string, templateKey: MarketingTemplateKey) {
  const html = `<div><h1>${escapeHtml(brandName)}</h1><p>Hola {{customerName}},</p>${brandGreeting(brandName, templateKey)}<p>{{couponCode}}</p><p><a href="{{unsubscribeUrl}}">No quiero recibir comunicaciones de marketing</a></p></div>`;
  const text = `${brandName}\n\nHola {{customerName}},\n\n${brandGreeting(brandName, templateKey).replace(/<[^>]+>/g, "")}\n\nCódigo: {{couponCode}}\n\nPara dejar de recibir comunicaciones: {{unsubscribeUrl}}`;
  return { html, text };
}

export function renderMarketingTemplate(
  templateHtml: string,
  templateText: string,
  variables: { customerName?: string; couponCode?: string | null; unsubscribeUrl: string },
) {
  const values = {
    customerName: escapeHtml(variables.customerName ?? "cliente"),
    couponCode: escapeHtml(variables.couponCode ?? ""),
    unsubscribeUrl: escapeHtml(variables.unsubscribeUrl),
  };
  const replace = (value: string) => value
    .replaceAll("{{customerName}}", values.customerName)
    .replaceAll("{{couponCode}}", values.couponCode)
    .replaceAll("{{unsubscribeUrl}}", values.unsubscribeUrl);
  return {
    html: sanitizeMarketingHtml(replace(templateHtml)),
    text: replace(templateText).replace(/<[^>]+>/g, "").slice(0, 100_000),
  };
}

function integerInRange(value: unknown, min: number, max: number): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= min && value <= max;
}

export function validateCampaignInput(input: unknown):
  | { ok: true; value: CampaignInput }
  | { ok: false; error: string } {
  if (!input || typeof input !== "object" || Array.isArray(input)) return { ok: false, error: "Datos de campaña inválidos." };
  const value = input as Record<string, unknown>;
  if (value.brandId !== "hanami" && value.brandId !== "mirador") return { ok: false, error: "Marca inválida." };
  const name = typeof value.name === "string" ? value.name.trim() : "";
  const subject = typeof value.subject === "string" ? value.subject.trim() : "";
  if (!name || name.length > 160 || !subject || subject.length > 240) return { ok: false, error: "Nombre y asunto son obligatorios." };
  const templateKey = MARKETING_TEMPLATE_KEYS.includes(value.templateKey as MarketingTemplateKey)
    ? value.templateKey as MarketingTemplateKey
    : "promotional_newsletter";
  const segment = value.segment && typeof value.segment === "object" && !Array.isArray(value.segment)
    ? value.segment as Record<string, unknown>
    : {};
  const normalizedSegment: MarketingSegment = {};
  if (segment.customerIds !== undefined) {
    if (!Array.isArray(segment.customerIds) || segment.customerIds.length > 500 || segment.customerIds.some((id) => typeof id !== "string")) return { ok: false, error: "Segmento de clientes inválido." };
    normalizedSegment.customerIds = segment.customerIds as string[];
  }
  for (const [key, min, max] of [["minPurchases", 1, 1000], ["minSpend", 0, 100_000_000], ["inactiveDays", 1, 3650], ["birthdayMonth", 1, 12]] as const) {
    if (segment[key] !== undefined && !integerInRange(segment[key], min, max)) return { ok: false, error: `Segmento ${key} inválido.` };
    if (segment[key] !== undefined) normalizedSegment[key] = segment[key] as never;
  }
  const maxRecipients = value.maxRecipients === undefined ? 1000 : value.maxRecipients;
  if (!integerInRange(maxRecipients, 1, 10000)) return { ok: false, error: "Límite de destinatarios inválido." };
  let couponConfig: CouponConfig | null = null;
  if (value.couponConfig !== undefined && value.couponConfig !== null) {
    if (!value.couponConfig || typeof value.couponConfig !== "object" || Array.isArray(value.couponConfig)) return { ok: false, error: "Cupón inválido." };
    const coupon = value.couponConfig as Record<string, unknown>;
    if (!["percentage", "fixed", "free_product"].includes(String(coupon.type))) return { ok: false, error: "Tipo de cupón inválido." };
    couponConfig = { type: coupon.type as CouponConfig["type"] };
    if (couponConfig.type !== "free_product") {
      if (!integerInRange(coupon.discountValue, 1, couponConfig.type === "percentage" ? 100 : 100_000_000)) return { ok: false, error: "Valor del cupón inválido." };
      couponConfig.discountValue = coupon.discountValue;
    } else if (typeof coupon.freeProductId !== "string" || !coupon.freeProductId.trim()) {
      return { ok: false, error: "El producto de recompensa es obligatorio." };
    } else couponConfig.freeProductId = coupon.freeProductId.trim();
    for (const key of ["minimumPurchase", "maxDiscount"] as const) {
      if (coupon[key] !== undefined && !integerInRange(coupon[key], 0, 100_000_000)) return { ok: false, error: "Restricción de cupón inválida." };
      if (coupon[key] !== undefined) couponConfig[key] = coupon[key] as number;
    }
    if (coupon.expiresAt !== undefined) {
      if (typeof coupon.expiresAt !== "string" || Number.isNaN(Date.parse(coupon.expiresAt))) return { ok: false, error: "Expiración del cupón inválida." };
      couponConfig.expiresAt = new Date(coupon.expiresAt).toISOString();
    }
    if (coupon.locationId !== undefined) {
      if (typeof coupon.locationId !== "string") return { ok: false, error: "Local del cupón inválido." };
      couponConfig.locationId = coupon.locationId;
    }
    if (coupon.channel !== undefined) {
      if (!["online", "pos", "both"].includes(String(coupon.channel))) return { ok: false, error: "Canal del cupón inválido." };
      couponConfig.channel = coupon.channel as CouponConfig["channel"];
    }
  }
  const scheduledAt = value.scheduledAt === null || value.scheduledAt === undefined ? null : typeof value.scheduledAt === "string" && !Number.isNaN(Date.parse(value.scheduledAt)) ? new Date(value.scheduledAt).toISOString() : undefined;
  if (scheduledAt === undefined) return { ok: false, error: "Fecha de programación inválida." };
  const template = defaultCampaignTemplate(value.brandId as BrandId, templateKey);
  const html = typeof value.templateHtml === "string" && value.templateHtml.trim() ? sanitizeMarketingHtml(value.templateHtml) : template.html;
  const text = typeof value.templateText === "string" && value.templateText.trim() ? value.templateText.trim().slice(0, 100_000) : template.text;
  return { ok: true, value: { brandId: value.brandId as BrandId, name, subject, templateKey, templateHtml: html, templateText: text, segment: normalizedSegment, couponConfig, scheduledAt, maxRecipients, status: scheduledAt ? "scheduled" : "draft" } };
}

export function marketingSender(brandId: BrandId): string | null {
  const value = brandId === "hanami" ? process.env.HANAMI_MARKETING_FROM : process.env.MIRADOR_MARKETING_FROM;
  return value?.trim() || null;
}

export function publicBrandBaseUrl(brandId: BrandId, request: Request): string {
  const configured = brandId === "hanami" ? process.env.HANAMI_PUBLIC_BASE_URL : process.env.MIRADOR_PUBLIC_BASE_URL;
  if (configured?.trim()) return configured.trim().replace(/\/$/, "");
  const host = request.headers.get("host")?.trim();
  const local = host && /^(?:[a-z0-9-]+\.)?localhost(?::\d+)?$|^127\.0\.0\.1(?::\d+)?$/.test(host);
  return local ? `http://${host}` : "";
}
