import {
  TerminalIntegrationDisabledError,
  type TerminalPaymentStatus,
  // @ts-expect-error Node's strip-types test runner imports this explicit .ts module.
} from "./terminal-payment.ts";

export const TUU_REMOTE_PAYMENT_CREATE_URL =
  "https://integrations.payment.haulmer.com/RemotePayment/v2/Create";
export const TUU_REMOTE_PAYMENT_STATUS_URL =
  "https://integrations.payment.haulmer.com/RemotePayment/v2/GetPaymentRequest";

export type TuuPaymentMethod = 0 | 1 | 2 | 3;
export type TuuDteType = 0 | 33 | 48 | 99;

export type TuuCustomField = {
  name: string;
  value: string;
  print?: boolean;
};

export type TuuExtraData = {
  exemptAmount?: number;
  customFields?: TuuCustomField[];
  sourceName?: string;
  sourceVersion?: string;
};

export type TuuRemotePaymentRequest = {
  idempotencyKey: string;
  amount: number;
  device: string;
  description: string;
  dteType: TuuDteType;
  cashbackAmount: number;
  tipAmount: number;
  paymentMethod: TuuPaymentMethod;
  extraData?: TuuExtraData;
};

export type TuuRemotePaymentInput = Omit<TuuRemotePaymentRequest, "idempotencyKey"> & {
  idempotencyKey: string;
};

function fail(message: string): never {
  throw new Error(`Configuración TUU inválida: ${message}`);
}
export function buildTuuRemotePaymentRequest(input: TuuRemotePaymentInput): TuuRemotePaymentRequest {
  if (!/^[a-zA-Z0-9-]{36}$/.test(input.idempotencyKey)) {
    fail("idempotencyKey debe tener 36 caracteres alfanuméricos o guiones");
  }
  if (!Number.isInteger(input.amount) || input.amount < 100 || input.amount > 99_999_999) {
    fail("amount debe ser un entero entre 100 y 99999999");
  }
  if (!Number.isInteger(input.cashbackAmount) || input.cashbackAmount < 0) {
    fail("cashbackAmount debe ser un entero no negativo");
  }
  if (!Number.isInteger(input.tipAmount) || input.tipAmount < 0) {
    fail("tipAmount debe ser un entero no negativo");
  }
  if (!input.device.trim()) fail("device es obligatorio");
  if (!input.description.trim()) fail("description es obligatorio");
  if (![0, 1, 2, 3].includes(input.paymentMethod)) fail("paymentMethod no es válido");
  if (![0, 33, 48, 99].includes(input.dteType)) fail("dteType no es válido");
  if (input.extraData?.customFields && input.extraData.customFields.length > 5) {
    fail("customFields no puede superar cinco elementos");
  }
  return {
    ...input,
    idempotencyKey: input.idempotencyKey,
    device: input.device.trim(),
    description: input.description.trim(),
  };
}

export function tuuApiHeaders(apiKey: string): Record<string, string> {
  if (!apiKey.trim()) fail("TUU API key es obligatoria para una llamada server-side");
  return {
    "Content-Type": "application/json",
    "X-API-Key": apiKey,
  };
}

export function tuuStatusUrl(idempotencyKey: string): string {
  if (!/^[a-zA-Z0-9-]{36}$/.test(idempotencyKey)) fail("idempotencyKey inválida");
  return `${TUU_REMOTE_PAYMENT_STATUS_URL}/${encodeURIComponent(idempotencyKey)}`;
}

export function normalizeTuuStatus(value: unknown): TerminalPaymentStatus {
  if (typeof value !== "string") return "unknown";
  switch (value.toLowerCase()) {
    case "pending": return "pending";
    case "sent": return "sent";
    case "processing": return "processing";
    case "completed": return "approved";
    case "failed": return "rejected";
    case "canceled": return "cancelled";
    default: return "unknown";
  }
}

export function assertTuuRuntimeEnabled(enabled: boolean): void {
  if (!enabled) throw new TerminalIntegrationDisabledError();
}

// The public reference documents request fields and status names, but not a
// stable response JSON shape or signed callback contract. Do not parse guessed
// fields or turn a raw response into approval until TUU supplies that contract.
export function parseTuuProviderResponse(response: unknown): never {
  void response;
  throw new Error("El esquema de respuesta TUU requiere confirmación contractual del comercio.");
}
