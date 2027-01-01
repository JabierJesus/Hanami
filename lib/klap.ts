import { getRuntimeConfig } from "./runtime-config";
import { isKlapWebhookSignatureValid } from "./klap-signature";
import { buildKlapWebhookUrl, type KlapWebhookEvent } from "./klap-webhook-url";
export { buildKlapWebhookUrl } from "./klap-webhook-url";
export type { KlapWebhookEvent } from "./klap-webhook-url";

type KlapUser = {
  email?: string;
  first_name?: string;
  phone?: string;
  country?: string;
};

export type KlapCreateOrderInput = {
  referenceId: string;
  idempotencyKey: string;
  amount: number;
  user: KlapUser;
  returnUrl: string;
  cancelUrl: string;
  webhookValidationUrl: string;
  webhookConfirmUrl: string;
  webhookRejectUrl: string;
};

export type KlapCreateOrderResponse = {
  order_id?: string;
  reference_id?: string;
  status?: string;
  redirect_url?: string;
};

type KlapErrorResponse = {
  code?: string;
  message?: string;
  http_status?: string;
};

export class KlapApiError extends Error {
  constructor(
    public readonly status: number,
    public readonly providerCode?: string,
    public readonly providerMessage?: string,
  ) {
    super(`Klap API error (${status})`);
  }
}

function getApiKey() {
  const apiKey = process.env.KLAP_API_KEY;
  const config = getRuntimeConfig();
  if (!apiKey || config.klapEnv !== "sandbox") {
    throw new Error("Klap sandbox credentials are not available");
  }
  return apiKey;
}

function getBaseUrl() {
  return getRuntimeConfig().klapApiBaseUrl;
}

export async function createKlapOrder(input: KlapCreateOrderInput) {
  const response = await fetch(`${getBaseUrl()}/payment-gateway/v1/orders`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      apikey: getApiKey(),
      "Idempotency-Key": input.idempotencyKey,
    },
    body: JSON.stringify({
      reference_id: input.referenceId,
      user: input.user,
      amount: { currency: "CLP", total: input.amount },
      methods: ["tarjetas"],
      description: `Pedido Hanami ${input.referenceId}`,
      customs: [
        { key: "tarjetas_expiration_minutes", value: "30" },
        { key: "tarjetas_delivery_type", value: "2" },
      ],
      urls: { return_url: input.returnUrl, cancel_url: input.cancelUrl },
      webhooks: {
        webhook_validation: input.webhookValidationUrl,
        webhook_confirm: input.webhookConfirmUrl,
        webhook_reject: input.webhookRejectUrl,
      },
    }),
    cache: "no-store",
  });

  const body = (await response.json().catch(() => null)) as
    | KlapCreateOrderResponse
    | KlapErrorResponse
    | null;

  if (!response.ok) {
    const errorBody = body as KlapErrorResponse | null;
    throw new KlapApiError(
      response.status,
      typeof errorBody?.code === "string" ? errorBody.code.slice(0, 40) : undefined,
      typeof errorBody?.message === "string" ? errorBody.message.slice(0, 200) : undefined,
    );
  }
  const successBody = body as KlapCreateOrderResponse | null;
  if (!successBody || typeof successBody.order_id !== "string" || typeof successBody.redirect_url !== "string") {
    throw new Error("Klap returned an invalid checkout response");
  }
  return successBody;
}

export function isValidKlapWebhookSignature(
  referenceId: string,
  klapOrderId: string,
  received: string | null,
) {
  if (!received) return false;
  try {
    return isKlapWebhookSignatureValid(referenceId, klapOrderId, getApiKey(), received);
  } catch {
    return false;
  }
}

export function getKlapWebhookBaseUrl() {
  return getRuntimeConfig().klapWebhookBaseUrl;
}

export function getKlapWebhookUrl(event: KlapWebhookEvent) {
  const config = getRuntimeConfig();
  if (!config.klapWebhookBaseUrl) {
    throw new Error("Klap webhook base URL is not configured");
  }

  const bypass =
    config.hanamiEnv === "staging" && config.vercelEnv === "preview"
      ? process.env.VERCEL_AUTOMATION_BYPASS_SECRET
      : undefined;
  return buildKlapWebhookUrl(config.klapWebhookBaseUrl, event, bypass);
}

export function getKlapReturnBaseUrl() {
  return getRuntimeConfig().klapReturnBaseUrl;
}
