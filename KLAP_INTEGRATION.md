# Klap integration plan

Status: discovery and architecture only. No application behavior or Supabase
schema has been modified.

## Confirmed payment requirements

- Klap will be the exclusive online payment provider.
- Bank transfers must be removed from the online checkout.
- Apple Pay and Google Pay are priorities, together with credit and debit cards,
  subject to Klap merchant support and the capabilities enabled for Hanami.
- Existing in-store payment functionality must remain unchanged. The POS flow
  currently supports its existing in-store payment methods independently of the
  online payment flow.

## Current backend behavior

The online checkout currently submits to [`app/api/orders/route.ts`](./app/api/orders/route.ts),
which calls the Supabase `create_online_order` RPC.

The live SQL definition of `create_online_order` has been inspected and confirms
that it:

- calculates prices server-side;
- validates promotions and usage limits;
- creates an order with `pending` status;
- immediately deducts inventory;
- records inventory movements;
- reserves promotion usage; and
- returns the order UUID, order number, and calculated total.

The live `cancel_order(uuid)` function has also been inspected. It:

- locks the order with `FOR UPDATE`;
- prevents duplicate cancellation;
- restores inventory;
- removes promotion redemptions;
- decrements promotion usage; and
- marks the order as cancelled.

### Important current limitation

`cancel_order` currently permits cancellation of `pending`, `preparing`,
`ready`, and `completed` orders. It does not validate a payment status because
there is no separate payment-status field today. This must be addressed in the
payment design before Klap payments can safely control fulfillment or refunds.

## Current database shape

The existing `orders` table has `payment_method` and `status` columns, but no
dedicated payment status or Klap/provider identifiers. The existing `status`
column currently represents fulfillment/order workflow state, so payment state
must be modeled separately rather than overloaded into `status`.

The repository does not contain the live schema or migrations. Any schema,
function, RLS, or permission change must therefore be prepared against the
inspected Supabase project and reviewed before execution.

## Klap sandbox

The currently known sandbox endpoint is:

<https://api-pasarela-sandbox.mcdesaqa.cl/payment-gateway/v1/orders>

Full API documentation and credentials are still pending. Do not infer or
invent Klap request formats, authentication headers, webhook payloads, response
fields, or status values until Klap documentation and merchant credentials are
available.

## Proposed implementation architecture

### 1. Separate order and payment lifecycles

Keep fulfillment status and payment status as independent state machines.

Example conceptual states:

- Fulfillment: existing `pending`, `preparing`, `ready`, `completed`, and
  `cancelled` states.
- Payment: `not_required`, `pending`, `approved`, `rejected`, `expired`,
  `abandoned`, `cancelled`, and potentially `refunded`, subject to the final
  Klap contract.

The exact names and database representation require confirmation before a
migration. An unpaid online card order must never enter `preparing`.

### 2. Preserve server-authoritative order creation

The server should continue to use `create_online_order` to calculate the final
price and enforce products, promotions, inventory, and usage limits. The payment
initiation request must use the total returned/calculated by the trusted server
flow, not a browser-supplied total.

The preferred transaction boundary should be decided after reviewing Klap’s
API:

1. Create a uniquely identifiable pending payment/order attempt on the server.
2. Obtain the server-calculated amount from the order transaction.
3. Initiate Klap payment using that amount and a server-generated idempotency or
   correlation value if Klap supports one.
4. Return only the Klap checkout/session information required by the browser.
5. Keep the order/payment in a non-fulfillable state until server-side approval
   is verified.

Because `create_online_order` immediately deducts inventory and reserves
promotion usage, abandoned, rejected, and expired payment paths must invoke a
safe compensating cancellation/release operation. The final design must avoid
creating a second order or double-reserving stock when a payment is retried.

### 3. Server-side approval and webhook reconciliation

Browser redirects, return URLs, and client-side success messages are not proof
of payment. Approval must be established server-side by one or both of the
following, as supported by Klap’s documentation:

- a server-to-server verification request to Klap; and/or
- a signed Klap webhook processed by a server-only route.

The payment handler must authenticate/verify the provider message, validate the
amount, currency, merchant/order reference, and expected state, then update the
payment record atomically. Webhook retries must be idempotent. A redirect may
only help the UI refresh status.

### 4. Atomic payment/fulfillment transitions

Payment approval and fulfillment transition must be concurrency-safe. The
database-side operation should lock the relevant order/payment row, reject
already-finalized or conflicting transitions, verify that the approved amount
matches the server-calculated order total, and only then allow fulfillment to
move from the initial pending state.

Cancellation and payment approval must be safe when they happen concurrently:

- a cancellation must not release inventory after an approval has already been
  accepted;
- an approval must not move a cancelled or expired order into fulfillment; and
- repeated provider events must not duplicate inventory, promotion, or order
  effects.

This likely requires new transactional SQL functions and constraints, but no
database change should be made until the state model and Klap contract are
approved.

### 5. Inventory and promotion handling

The current order RPC reserves inventory and promotion usage immediately. The
implementation must define one explicit policy:

- keep those reservations while payment is pending and release them on
  rejection, expiration, abandonment, or timeout; or
- introduce a pending-payment reservation model with an explicit expiry.

Whichever policy is selected, release must be atomic and idempotent, must reuse
the locking guarantees of `cancel_order` or a new dedicated function, and must
not allow a late approval to resurrect a released order.

### 6. Duplicate prevention

The server should generate a stable payment-attempt/correlation identifier and
persist the relationship between the Hanami order and Klap payment before
retries can create another attempt. The design should cover:

- double-clicks on the checkout button;
- browser refreshes and repeated return URLs;
- retried API requests;
- repeated or out-of-order webhooks;
- a payment provider timeout followed by a successful provider charge; and
- a user starting a second payment for the same order.

Use database uniqueness and transactional checks where possible. Do not rely on
client state alone.

### 7. Security and permissions review

Before implementation, review:

- `SECURITY DEFINER` functions, including their `search_path`, ownership, and
  `EXECUTE` permissions;
- RLS policies and whether service-role calls bypass protections intended for
  public routes;
- exact access to payment identifiers and customer data;
- webhook signature verification and replay protection;
- server-only storage of Klap credentials; and
- logging rules that prevent card data, secrets, or sensitive provider payloads
  from being written to logs.

Klap credentials must remain server-side and must never be exposed through
`NEXT_PUBLIC_*` variables or browser bundles.

## Anticipated application boundaries

The eventual implementation will likely involve:

- an online checkout that offers only Klap-backed payment options supported by
  the merchant, with Apple Pay/Google Pay availability determined by Klap;
- a server route that creates or resumes a payment attempt using the trusted
  order total;
- a server-only Klap client module whose request/response types are based only
  on the official Klap documentation;
- a Klap webhook/verification route with signature and idempotency handling;
- order/payment status display in confirmation and admin order views; and
- database functions or constraints for atomic approval, expiration, release,
  and cancellation.

The POS routes and in-store payment methods should not be routed through the
online Klap flow unless explicitly requested later.

## Required information before implementation

1. Klap API documentation and sandbox credentials.
2. Supported payment method configuration for cards, Apple Pay, and Google Pay.
3. Klap’s authentication, amount/currency, order reference, idempotency,
   approval, rejection, expiration, refund, and webhook specifications.
4. The merchant’s desired reservation timeout and cancellation/refund policy.
5. Live SQL definitions, RLS policies, and permissions for the relevant order,
   inventory, promotion, and cancellation functions.
6. Approval of the proposed payment/fulfillment state model and migration plan.

Until these items are available, no Klap request format, credential usage,
database migration, or application behavior should be implemented.

The detailed read-only sequencing plan is documented in
[`KLAP_IMPLEMENTATION_PLAN.md`](./KLAP_IMPLEMENTATION_PLAN.md).

## Security audit implications

The read-only audit performed after connecting Supabase MCP confirmed the
following implementation constraints:

- The server client uses the secret key and the live `service_role` bypasses
  RLS. Public Route Handlers, not database policies, are currently the effective
  authorization boundary.
- All audited public tables have RLS enabled but no policies. This is consistent
  with the service-role server architecture, but it should not be mistaken for
  a complete defense if the secret key is exposed or a new client path is added.
- `create_online_order`, `cancel_order`, and POS/inventory mutator RPCs are
  `SECURITY DEFINER`, owned by `postgres`, configured with `search_path=public`,
  and executable by `service_role` but not `anon` or `authenticated`.
- `apply_promotion` and `calculate_quantity_discount` are also `SECURITY
  DEFINER` and executable by `anon`/`authenticated` through PUBLIC grants.
  They were not observed to write data during the audit, but their intended
  public exposure should be reviewed.
- `create_online_order` has no idempotency/payment-attempt input and immediately
  reserves stock and promotion usage. Klap initiation must not create a second
  order on retry.
- `cancel_order` locks the order and compensates stock/promotion effects, but
  has no payment-status guard. Its cancellation semantics must be reconciled
  with approval, expiry, rejection, refund, and webhook replay.
- The admin/POS guard verifies Supabase claims but does not verify an explicit
  admin role. Klap webhook routes must not rely on that browser/admin guard;
  they must authenticate the provider independently and remain server-only.

These are documented findings only. No permissions, functions, schema, or
application code were changed.
