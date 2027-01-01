export const WHOLESALE_INQUIRY_TYPES = [
  "cafeteria",
  "restaurante",
  "reventa",
  "evento_corporativo",
  "evento_particular",
  "otro",
] as const;

export const WHOLESALE_PRODUCTS = [
  "Mochis",
  "Taiyakis",
  "Onigiris",
  "Dorayakis",
  "Helados",
  "Mote con huesillos",
  "Otros",
] as const;

export const WHOLESALE_FREQUENCIES = [
  "Una vez",
  "Semanal",
  "Quincenal",
  "Mensual",
  "AÃºn no lo sÃ©",
] as const;

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export type WholesaleInquiry = {
  name: string;
  email: string;
  phone: string;
  company: string;
  inquiryType: (typeof WHOLESALE_INQUIRY_TYPES)[number];
  products: string[];
  quantity: string;
  frequency: string;
  estimatedDate: string;
  comuna: string;
  comments: string;
};

export type WholesaleInquiryPayload = Partial<WholesaleInquiry> & {
  website?: unknown;
};

export type ValidationResult =
  | { ok: true; value: WholesaleInquiry }
  | { ok: false; error: string };

function text(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const cleaned = value.trim();
  return cleaned.length <= max ? cleaned : null;
}

function requiredText(value: unknown, label: string, max: number): string | ValidationResult {
  const cleaned = text(value, max);
  if (!cleaned) return { ok: false, error: `${label} es obligatorio.` };
  return cleaned;
}

function isInquiryType(value: unknown): value is WholesaleInquiry["inquiryType"] {
  return typeof value === "string" && WHOLESALE_INQUIRY_TYPES.includes(value as WholesaleInquiry["inquiryType"]);
}

export function validateWholesaleInquiry(input: WholesaleInquiryPayload): ValidationResult {
  if (typeof input.website === "string" && input.website.trim()) {
    return { ok: true, value: {} as WholesaleInquiry };
  }

  const name = requiredText(input.name, "El nombre", 100);
  if (typeof name !== "string") return name;

  const email = text(input.email, 254)?.toLowerCase();
  if (!email || !EMAIL_PATTERN.test(email)) {
    return { ok: false, error: "Ingresa un correo electrÃ³nico vÃ¡lido." };
  }

  const phone = requiredText(input.phone, "El telÃ©fono o WhatsApp", 30);
  if (typeof phone !== "string") return phone;

  const company = text(input.company, 150) ?? "";
  if (input.company !== undefined && typeof input.company !== "string") {
    return { ok: false, error: "La empresa no es vÃ¡lida." };
  }

  if (!isInquiryType(input.inquiryType)) {
    return { ok: false, error: "Selecciona el tipo de consulta." };
  }

  if (!Array.isArray(input.products) || input.products.length === 0 || input.products.length > WHOLESALE_PRODUCTS.length) {
    return { ok: false, error: "Selecciona al menos un producto." };
  }
  const products = input.products.filter((product): product is string =>
    typeof product === "string" && WHOLESALE_PRODUCTS.includes(product as (typeof WHOLESALE_PRODUCTS)[number]),
  );
  if (products.length !== input.products.length) {
    return { ok: false, error: "La selecciÃ³n de productos no es vÃ¡lida." };
  }

  const quantity = requiredText(input.quantity, "La cantidad aproximada", 100);
  if (typeof quantity !== "string") return quantity;

  const frequency = requiredText(input.frequency, "La frecuencia de compra", 100);
  if (typeof frequency !== "string") return frequency;

  const estimatedDate = text(input.estimatedDate, 10) ?? "";
  if (estimatedDate && !/^\d{4}-\d{2}-\d{2}$/.test(estimatedDate)) {
    return { ok: false, error: "La fecha estimada no es vÃ¡lida." };
  }

  const comuna = requiredText(input.comuna, "La comuna", 100);
  if (typeof comuna !== "string") return comuna;

  const comments = text(input.comments, 2000) ?? "";
  if (input.comments !== undefined && typeof input.comments !== "string") {
    return { ok: false, error: "Los comentarios no son vÃ¡lidos." };
  }

  return {
    ok: true,
    value: {
      name,
      email,
      phone,
      company,
      inquiryType: input.inquiryType,
      products,
      quantity,
      frequency,
      estimatedDate,
      comuna,
      comments,
    },
  };
}

export function isHoneypotSubmission(input: WholesaleInquiryPayload): boolean {
  return typeof input.website === "string" && input.website.trim().length > 0;
}

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (character) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  })[character] ?? character);
}

function displayDate(value: string): string {
  return value || "No indicada";
}

const inquiryTypeLabels: Record<WholesaleInquiry["inquiryType"], string> = {
  cafeteria: "CafeterÃ­a",
  restaurante: "Restaurante",
  reventa: "Reventa",
  evento_corporativo: "Evento corporativo",
  evento_particular: "Evento particular",
  otro: "Otro",
};

export function buildWholesaleEmail(
  inquiry: WholesaleInquiry,
  brandLabel = "HANAMI",
  brandName = "Hanami",
) {
  const rows = [
    ["Nombre", inquiry.name],
    ["Correo", inquiry.email],
    ["TelÃ©fono / WhatsApp", inquiry.phone],
    ["Empresa", inquiry.company || "No indicada"],
    ["Tipo de consulta", inquiryTypeLabels[inquiry.inquiryType]],
    ["Productos", inquiry.products.join(", ")],
    ["Cantidad aproximada", inquiry.quantity],
    ["Frecuencia", inquiry.frequency],
    ["Fecha estimada", displayDate(inquiry.estimatedDate)],
    ["Comuna", inquiry.comuna],
  ] as const;
  const htmlRows = rows.map(([label, value]) =>
    `<tr><th align="left" style="padding:8px 16px 8px 0">${escapeHtml(label)}</th><td style="padding:8px 0">${escapeHtml(value)}</td></tr>`,
  ).join("");
  const escapedComments = escapeHtml(inquiry.comments || "Sin comentarios adicionales").replace(/\n/g, "<br />");
  const textRows = rows.map(([label, value]) => `${label}: ${value}`).join("\n");
  const text = `Marca: ${brandName}\n${textRows}\n\nComentarios:\n${inquiry.comments || "Sin comentarios adicionales"}`;

  return {
    subject: `[${brandLabel}] Nueva solicitud mayorista`,
    replyTo: inquiry.email,
    html: `<div style="font-family:Arial,sans-serif;color:#2B1A16"><h1>[${escapeHtml(brandLabel)}] Nueva solicitud mayorista</h1><p>Marca: ${escapeHtml(brandName)}</p><table>${htmlRows}</table><h2>Comentarios</h2><p>${escapedComments}</p></div>`,
    text,
  };
}
