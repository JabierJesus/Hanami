import { Resend } from "resend";
import { NextResponse } from "next/server";
import { enforceRateLimit } from "@/lib/rate-limit";
import {
  buildWholesaleEmail,
  isHoneypotSubmission,
  validateWholesaleInquiry,
  type WholesaleInquiryPayload,
} from "@/lib/wholesale-inquiry";
import { getBrandConfig, resolveBrandFromRequest } from "@/lib/brand-config";

export const runtime = "nodejs";

const MAX_BODY_LENGTH = 20_000;

export async function POST(request: Request) {
  const brandId = resolveBrandFromRequest(request);
  if (!brandId) return NextResponse.json({ error: "Dominio de tienda no reconocido." }, { status: 421 });
  const brand = getBrandConfig(brandId);
  const limited = await enforceRateLimit(request, "wholesale_inquiry");
  if (limited) return limited;

  let body: WholesaleInquiryPayload;
  try {
    const raw = await request.text();
    if (raw.length > MAX_BODY_LENGTH) {
      return NextResponse.json({ error: "La solicitud es demasiado grande." }, { status: 413 });
    }
    const parsed = JSON.parse(raw) as unknown;
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return NextResponse.json({ error: "Solicitud inválida." }, { status: 400 });
    }
    body = parsed as WholesaleInquiryPayload;
  } catch {
    return NextResponse.json({ error: "Solicitud inválida." }, { status: 400 });
  }

  const validation = validateWholesaleInquiry(body);
  if (!validation.ok) return NextResponse.json({ error: validation.error }, { status: 400 });

  if (isHoneypotSubmission(body)) {
    return NextResponse.json({ success: true });
  }

  const apiKey = process.env.RESEND_API_KEY;
  const from = process.env.WHOLESALE_EMAIL_FROM;
  const to = process.env.WHOLESALE_EMAIL_TO;
  if (!apiKey || !from || !to) {
    return NextResponse.json({ error: "El formulario no está disponible temporalmente." }, { status: 503 });
  }

  const email = buildWholesaleEmail(validation.value, brand.shortLabel, brand.displayName);
  try {
    const resend = new Resend(apiKey);
    const result = await resend.emails.send({
      from,
      to: [to],
      replyTo: email.replyTo,
      subject: email.subject,
      html: email.html,
      text: email.text,
    });
    if (result.error) {
      console.error("Wholesale email delivery failed", {
        name: result.error.name,
        statusCode: result.error.statusCode,
      });
      return NextResponse.json({ error: "No se pudo enviar la consulta." }, { status: 502 });
    }
    return NextResponse.json({ success: true });
  } catch (error) {
    console.error("Wholesale email delivery failed", {
      name: error instanceof Error ? error.name : "UnknownError",
    });
    return NextResponse.json({ error: "No se pudo enviar la consulta." }, { status: 502 });
  }
}
