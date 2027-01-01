import {
  assertTerminalAssignment,
  normalizeTerminalStatus,
  TerminalPaymentConflictError,
  type TerminalAssignment,
  type TerminalPayment,
  type TerminalPaymentIntent,
  type TerminalProvider,
  type TerminalPaymentStatus,
  // @ts-expect-error Node's strip-types test runner imports this explicit .ts module.
} from "./terminal-payment.ts";

/** Test-only provider. It is not imported by staff routes or production code. */
export class MockTerminalProvider implements TerminalProvider {
  readonly name = "mock";
  private readonly payments = new Map<string, TerminalPayment>();
  private readonly fingerprints = new Map<string, string>();
  private sequence = 0;

  async createPayment(intent: TerminalPaymentIntent, terminal: TerminalAssignment): Promise<TerminalPayment> {
    assertTerminalAssignment(terminal, intent.locationId);
    const fingerprint = JSON.stringify({
      orderId: intent.orderId,
      locationId: intent.locationId,
      terminalId: intent.terminalId,
      amount: intent.amount,
      currency: intent.currency,
    });
    const prior = this.payments.get(intent.idempotencyKey);
    if (prior) {
      if (this.fingerprints.get(intent.idempotencyKey) !== fingerprint) {
        throw new TerminalPaymentConflictError("La clave de idempotencia fue reutilizada para otro cobro.");
      }
      return prior;
    }
    if ([...this.payments.values()].some((payment) => payment.orderId === intent.orderId &&
      ["pending", "sent", "processing", "unknown"].includes(payment.status))) {
      throw new TerminalPaymentConflictError("El pedido ya tiene un cobro terminal pendiente o ambiguo.");
    }
    const payment: TerminalPayment = {
      ...intent,
      provider: this.name,
      providerReference: `mock-${++this.sequence}`,
      status: "pending",
    };
    this.fingerprints.set(intent.idempotencyKey, fingerprint);
    this.payments.set(intent.idempotencyKey, payment);
    return payment;
  }

  async getPaymentStatus(payment: TerminalPayment): Promise<TerminalPaymentStatus> {
    return this.payments.get(payment.idempotencyKey)?.status ?? "unknown";
  }

  async cancelPayment(payment: TerminalPayment): Promise<TerminalPaymentStatus> {
    const current = this.payments.get(payment.idempotencyKey);
    if (!current) return "unknown";
    if (["approved", "committed"].includes(current.status)) {
      throw new TerminalPaymentConflictError("Un cobro aprobado requiere reconciliación; no se cancela localmente.");
    }
    const next = { ...current, status: "cancelled" as const };
    this.payments.set(payment.idempotencyKey, next);
    return next.status;
  }

  async reconcilePayment(payment: TerminalPayment): Promise<TerminalPaymentStatus> {
    return this.payments.get(payment.idempotencyKey)?.status ?? "unknown";
  }

  setProviderStatus(idempotencyKey: string, providerStatus: string): TerminalPayment {
    const current = this.payments.get(idempotencyKey);
    if (!current) throw new Error("Mock payment not found");
    const next = { ...current, status: normalizeTerminalStatus(providerStatus) };
    this.payments.set(idempotencyKey, next);
    return next;
  }
}
