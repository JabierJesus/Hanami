export type TerminalPaymentChannel =
  | "cash"
  | "manual_external_card"
  | "manual_transfer"
  | "tuu_integrated_card";

export type TerminalPaymentStatus =
  | "pending"
  | "sent"
  | "processing"
  | "approved"
  | "rejected"
  | "cancelled"
  | "expired"
  | "unknown"
  | "reconciliation_required"
  | "committed";

export type TerminalAssignment = {
  id: string;
  locationId: string;
  provider: string;
  providerTerminalId: string;
  displayName: string;
  active: boolean;
};

export type TerminalPaymentIntent = {
  orderId: string;
  locationId: string;
  terminalId: string;
  amount: number;
  currency: "CLP";
  idempotencyKey: string;
};

export type TerminalPayment = TerminalPaymentIntent & {
  provider: string;
  providerReference: string | null;
  status: TerminalPaymentStatus;
};

export type TerminalProvider = {
  readonly name: string;
  createPayment(intent: TerminalPaymentIntent, terminal: TerminalAssignment): Promise<TerminalPayment>;
  getPaymentStatus(payment: TerminalPayment): Promise<TerminalPaymentStatus>;
  cancelPayment(payment: TerminalPayment): Promise<TerminalPaymentStatus>;
  reconcilePayment(payment: TerminalPayment): Promise<TerminalPaymentStatus>;
};

export class TerminalIntegrationDisabledError extends Error {
  constructor() {
    super("La integración de terminales está deshabilitada.");
    this.name = "TerminalIntegrationDisabledError";
  }
}
export class TerminalAssignmentError extends Error {
  constructor(message = "El terminal no está autorizado para este local.") {
    super(message);
    this.name = "TerminalAssignmentError";
  }
}

export class TerminalPaymentConflictError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "TerminalPaymentConflictError";
  }
}

export class UnsupportedTerminalOperationError extends Error {
  constructor(operation: string) {
    super(`La operación de terminal no está soportada: ${operation}.`);
    this.name = "UnsupportedTerminalOperationError";
  }
}

export function assertTerminalAssignment(
  terminal: TerminalAssignment,
  locationId: string,
): void {
  if (!terminal.active || terminal.locationId !== locationId) {
    throw new TerminalAssignmentError();
  }
}

export function assertIntegratedTerminalEnabled(enabled: boolean): void {
  if (!enabled) throw new TerminalIntegrationDisabledError();
}

export function normalizeTerminalStatus(value: string): TerminalPaymentStatus {
  switch (value.trim().toLowerCase()) {
    case "pending": return "pending";
    case "sent": return "sent";
    case "processing": return "processing";
    case "completed":
    case "approved": return "approved";
    case "failed":
    case "rejected": return "rejected";
    case "canceled":
    case "cancelled": return "cancelled";
    case "expired": return "expired";
    case "committed": return "committed";
    default: return "unknown";
  }
}

export function canCommitTerminalPayment(payment: TerminalPayment): boolean {
  return payment.status === "approved";
}

export function commitTerminalPayment(payment: TerminalPayment): { payment: TerminalPayment; committed: boolean } {
  if (payment.status === "committed") return { payment, committed: false };
  if (!canCommitTerminalPayment(payment)) {
    throw new TerminalPaymentConflictError("Sólo un pago aprobado puede comprometer inventario.");
  }
  return { payment: { ...payment, status: "committed" }, committed: true };
}
