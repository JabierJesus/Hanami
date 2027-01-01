# Klap payment lifecycle status

This is a technical status document for the current hosted staging integration.
It does not authorize live payments, production Klap, a hosted lifecycle
migration or a provider operation that is not documented by Klap.

## Confirmed application behavior

- The browser never supplies the trusted payment total. The server calculates
  and forwards the RPC result to the Klap client.
- Online orders carry a separate payment lifecycle from fulfillment status.
- Payment callbacks are verified server-side, check the order reference and
  amount, and use database idempotency for repeated events.
- Invalid signatures, unknown references and amount mismatches fail closed.
- Provider retries do not create a second payment event because the event key is
  unique.
- The online checkout remains disabled in the current Preview deployment.
- POS cash and bank-transfer behavior remains independent of online Klap.

The existing application code and earlier hosted Sandbox validation are the
source for these statements. No claim here changes the provider contract.

## Reservation and fulfillment findings

Approved reservations are intentionally retained until fulfillment. The
expiration scheduler handles pending, rejected and not-required payment states;
it does not release an approved reservation. The fulfillment RPC is idempotent:
the first commit changes reserved stock to committed stock and a repeated
commit returns no second commitment. Cancellation of an approved/committed
online order does not incorrectly restore stock; any refund or compensation
must be handled through a separately verified provider workflow.

The disposable SQL regression suite covers:

- approved reservation excluded from expiration;
- approved fulfillment commits exactly once;
- repeated fulfillment is harmless;
- cancellation does not restore an approved commitment; and
- a late approval after an expired reservation cannot become fulfillable.

## Prepared but unapplied correction

`supabase/migrations/20270101000200_payment_late_approval_status_correction.sql`
adds a trigger that normalizes a still-pending order to `cancelled` when a
verified late approval requires reconciliation and the reservation is still
reserved. It releases only the reserved amount through the existing release
helper and preserves payment/audit evidence. It does not cancel an order that
already has an accepted approved payment.

The migration passed disposable SQL tests through
`npm run test:sql`. It was not included in the hosted migration dry-run and was
not applied to `qxrqxkoxmyqptdzieyle`.

## Klap contract boundary

The official Klap documentation publishes Checkout/webhook behavior, but the
merchant-authenticated cancellation, rejection-card semantics, refund
contract, reconciliation lookup and terminal API required for the unresolved
cases are not established by this repository's public evidence. Klap's public
[webhook documentation](https://developers.klap.cl/webhooks) requires a
successful 2xx response for accepted events and describes retry/reversal
behavior; it does not substitute for a merchant-specific cancellation/refund
contract.

The previous cancellation HTTP 500 therefore remains an unresolved provider
integration question. Hanami must not claim cancellation success, invent a new
endpoint, or convert a browser redirect into payment approval. While unresolved:

1. Keep checkout disabled.
2. Treat ambiguous provider outcomes as `unknown` and block blind retries.
3. Preserve the payment event and reconciliation audit trail.
4. Do not fulfill an expired, cancelled or late-approved order without a
   verified reconciliation decision.
5. Request the authenticated Klap contract and a provider-generated rejection
   event before claiming those scenarios as provider-tested.

## Required Klap support questions

Send Klap a sanitized request containing only the Preview deployment hostname,
correlation ID, internal order/payment IDs, amount, HTTP status, timestamp and
provider response code. Do not attach credentials, signatures, customer data or
raw webhook bodies. Ask for:

- the supported cancellation endpoint, HTTP method and authenticated payload;
- whether cancellation is allowed before approval, after approval or only as a
  refund;
- the exact provider-generated rejection event and status values;
- webhook retry and idempotency semantics;
- status lookup and reconciliation APIs;
- late approval behavior after local cancellation or expiration; and
- merchant requirements for refunds and SII receipts.
