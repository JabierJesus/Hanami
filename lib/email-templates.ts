import type { BrandId } from "@/lib/brand-config";
import { escapeHtml, sanitizeMarketingHtml } from "@/lib/marketing";

export type ReceiptEmailData = {
  brandId: BrandId;
  brandName: string;
  customerName: string;
  orderNumber: number;
  orderStatus: string;
  paymentMethod: string;
  total: number;
  locationName: string;
  locationAddress?: string | null;
  items: Array<{ productName: string; quantity: number; unitPrice: number }>;
};

const money = (value: number) => `$${Math.max(0, Math.trunc(value)).toLocaleString("es-CL")}`;

export function buildReceiptEmail(data: ReceiptEmailData) {
  const itemRows = data.items.map((item) => `<tr><td>${escapeHtml(item.productName)}</td><td>${item.quantity}</td><td>${money(item.unitPrice * item.quantity)}</td></tr>`).join("");
  const location = [data.locationName, data.locationAddress].filter((value): value is string => Boolean(value)).map((value) => escapeHtml(value)).join(" · ");
  const html = sanitizeMarketingHtml(`<div><h1>${escapeHtml(data.brandName)}</h1><h2>Comprobante de compra #${data.orderNumber}</h2><p>Hola ${escapeHtml(data.customerName)}, gracias por tu compra.</p><table><thead><tr><th>Producto</th><th>Cantidad</th><th>Total</th></tr></thead><tbody>${itemRows}</tbody></table><p><strong>Total: ${money(data.total)}</strong></p><p>Medio de pago: ${escapeHtml(data.paymentMethod)}</p><p>Local: ${location}</p><p>Estado: ${escapeHtml(data.orderStatus)}</p><p>Este correo es un comprobante operativo y no reemplaza una boleta o factura tributaria.</p></div>`);
  const text = `${data.brandName}\nComprobante de compra #${data.orderNumber}\n\n${data.items.map((item) => `${item.productName} x${item.quantity}: ${money(item.unitPrice * item.quantity)}`).join("\n")}\n\nTotal: ${money(data.total)}\nMedio de pago: ${data.paymentMethod}\nLocal: ${location}\nEstado: ${data.orderStatus}\n\nEste correo es un comprobante operativo y no reemplaza una boleta o factura tributaria.`;
  return { subject: `${data.brandName} · compra #${data.orderNumber}`, html, text };
}

export function buildTransactionalEmail(kind: string, data: ReceiptEmailData) {
  const receipt = buildReceiptEmail(data);
  const labels: Record<string, string> = {
    order_confirmation: "Confirmación de pedido",
    receipt: "Comprobante de compra",
    pickup_ready: "Tu pedido está listo para retirar",
  };
  const label = labels[kind] || labels.receipt;
  return {
    subject: `${data.brandName} · ${label} #${data.orderNumber}`,
    html: receipt.html.replace(`<h2>Comprobante de compra #${data.orderNumber}</h2>`, `<h2>${escapeHtml(label)} #${data.orderNumber}</h2>`),
    text: `${label}\n\n${receipt.text}`,
  };
}

export function buildLoyaltyAccessEmail(brandName: string, customerName: string, accessUrl: string) {
  const safeBrand = escapeHtml(brandName);
  const safeName = escapeHtml(customerName || "cliente");
  const safeUrl = escapeHtml(accessUrl);
  return {
    subject: `${brandName} · tu tarjeta de fidelización`,
    html: sanitizeMarketingHtml(`<div><h1>${safeBrand}</h1><p>Hola ${safeName},</p><p>Aquí tienes un enlace seguro para consultar tu tarjeta de fidelización.</p><p><a href="${safeUrl}">Ver mi tarjeta</a></p><p>El enlace vence en 15 minutos. Si no solicitaste este acceso, puedes ignorar este mensaje.</p></div>`),
    text: `${brandName}\n\nHola ${customerName || "cliente"},\n\nConsulta tu tarjeta de fidelización: ${accessUrl}\n\nEl enlace vence en 15 minutos.`,
  };
}
