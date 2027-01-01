# Klap payment and order idempotency implementation plan

Status: planning plus isolated local Phase 1 validation. No remote database
changes, Klap API formats, headers, response fields, webhook payloads, or
provider-specific status names are invented here.

## Goals

1. Retries must not create duplicate logical orders or payment attempts.
2. Klap must receive the trusted server-calculated total.
3. Unpaid online orders must never enter preparation.
4. Inventory and promotion reservations must be released exactly once.
5. Approval, expiry, cancellation, and webhook replay must be concurrency-safe.
6. Existing POS behavior and in-store payment methods must remain independent.

## Phase 0: Klap contract prerequisites

Obtain and review official Klap documentation and sandbox credentials before
writing a Klap client. Confirm only documented details: authentication, amount
and currency representation, payment creation and verification, browser return
behavior, webhook signing/retries/event identity, expiration, refunds, and
supported card/Apple Pay/Google Pay capabilities.

No request types, headers, webhook payloads, or provider status names should be
invented. Credentials remain server-only and never use `NEXT_PUBLIC_*` names.

## Phase 1: development reset, then order creation idempotency

Hanami is still in development. The connected database contains disposable
test orders and provisional catalog data, and the final menu has not been
approved. Review [HANAMI_DEVELOPMENT_CLEANUP.sql](./HANAMI_DEVELOPMENT_CLEANUP.sql)
manually first. It preserves customers, locations, `admin_users`, Auth users,
security policies, functions and configuration. Product deletion uses an
explicit allow-list because product names do not reliably identify test data.

Then review [KLAP_PHASE1_DATABASE_MIGRATION.sql](./KLAP_PHASE1_DATABASE_MIGRATION.sql).
It refuses to run while orders remain and therefore does not carry historical
`legacy_unverified` payment compatibility. New order RPCs must explicitly set
`order_channel` (`online` or `pos`), payment state and reservation state. POS
remains independent of Klap and uses `not_required` for payment state.

- Accept a bounded idempotency key through the final approved request contract.
- Keep the same key across browser retries, refresh recovery, and network
  ambiguity; generate a new key only for a deliberate new checkout.
- Treat the key as retry identity, not authentication.
- Persist a server-managed key bound to the resulting order/payment attempt,
  request fingerprint, server-calculated total, and lifecycle result.
- Enforce uniqueness at the database level.
- Reuse of a key with a different cart, location, customer, or total must fail
  without creating a second order.
- Claim the key transactionally before invoking order creation. The current
  `create_online_order` RPC creates an order, deducts inventory, and reserves
  promotion usage, so retries must not call it twice for one logical request.

The reviewed migration provides `order_idempotency`, a unique order key,
server-derived payment-attempt amounts, and a one-pending-attempt index. The
cleanup and migration are manual-review artifacts only; no destructive SQL has
been executed.

### Required application compatibility changes

Before enabling the migration in production:

- The current [app/api/orders/route.ts](./app/api/orders/route.ts) generates
  and persists one bounded idempotency key per checkout retry, computes a
  server-side request fingerprint, stops accepting online bank transfer, and
  calls the new `create_online_order` contract by named arguments. Its current
  ten named arguments are compatible with the migration's eleven-argument
  function because `p_reservation_expires_at` has a server-side default; the
  final payment adapter may pass an explicit reservation deadline if needed.
- Add server-only payment-intent/attempt handling through
  `create_payment_attempt`; use the returned server amount and never the
  browser total.
- Add a server-only provider verification/webhook route after the official Klap
  contract is available. It must call the locked payment transition RPCs and
  record webhook identity/idempotency without trusting redirects.
- Update [app/api/admin/pos/route.ts](./app/api/admin/pos/route.ts) only as
  needed for response compatibility; its existing `efectivo` and
  `transferencia` request contract remains valid.
- Ensure [app/api/admin/orders/status/route.ts](./app/api/admin/orders/status/route.ts)
  treats database rejection of unpaid online fulfillment as authoritative and
  does not offer a client-side bypass.
- Update order/customer-facing response types and admin UI to display payment
  state separately from fulfillment state.

## Phase 2: separate payment and fulfillment states

Keep the existing fulfillment `status` separate from payment state.

Fulfillment remains conceptually:

`pending` → `preparing` → `ready` → `completed`, with `cancelled` handled by
the approved cancellation policy.

Payment needs provider-confirmed lifecycle states such as pending, approved,
rejected, expired/abandoned, cancelled, and possibly refunded. The final names
must follow the Klap contract. Store provider references and timestamps
separately from the existing `payment_method` label.

## Phase 3: payment gate before preparation

- Online orders may enter `preparing` only when payment is server-side approved.
- Pending, rejected, expired, abandoned, or cancelled online payments must be
  rejected by the fulfillment transition.
- The admin Route Handler may provide an early UX check, but a database-side
  transition function must be authoritative.
- POS/offline orders retain their existing in-store rules and do not require
  Klap payment state.

## Phase 4: inventory and promotion reservations

The recommended initial policy is to hold current inventory and promotion
reservations for a configured pending-payment period, then release them through
one atomic, idempotent operation on rejection, abandonment, expiry, or approved
cancellation.

That operation must lock the order/payment attempt, verify it is releasable,
restore stock with compensating movements, remove the promotion redemption,
decrement usage once, record terminal state, and reject later approval. Replays
must not restore stock or decrement usage twice.

## Phase 5: concurrent transitions

Approval, cancellation, and expiry must lock the same order/payment row and use
one state-transition mechanism:

- approval verifies payable state, provider reference, amount, and currency;
- cancellation refuses terminal/conflicting state and releases only once;
- expiry wins only while payment is pending and the deadline has passed;
- the first valid terminal transition wins; later requests return the finalized
  state without undoing effects; and
- late approval cannot resurrect a cancelled or expired order.

Do not rely on JavaScript timing, browser redirects, or client state.

## Phase 6: webhook idempotency

After the official Klap webhook contract is available, the server-only webhook
route must verify the provider signature/authentication, validate documented
merchant/order reference and amount, record a unique event identity before
applying effects, and use the locked database transition. Replayed or
out-of-order events must be harmless. Browser redirects can refresh UI state but
cannot prove payment.

If Klap has no event ID, use a stable fingerprint only if the official contract
defines sufficient fields; do not invent one now.

## Phase 7: preserve POS

- Keep `create_pos_order` and current POS methods (`efectivo` and
  `transferencia`) independent of Klap.
- Keep the existing POS role boundary: `admin` and `pos` may use POS; other
  admin mutations remain `admin`-only.
- If shared transition functions are added, branch explicitly by online/POS
  channel so POS is not routed through online payment rules.
- Regression-test POS inventory, movements, customer association, and payment
  methods in staging.

## Security and migration review gates

Before any migration, review new/changed SECURITY DEFINER functions for trusted
`search_path`, schema qualification, owner, EXECUTE grants, RLS interaction,
lock ordering, and idempotent terminal-state behavior. Keep the service-role
client server-only; provider authentication must not use browser authorization.

Use read-only inspection first to confirm order/payment columns, constraints,
RPC definitions/grants, inventory and promotion relationships, RLS policies,
and POS signatures. Then test in a staging branch: duplicate requests,
same-key/different-cart reuse, replayed webhooks, approval/cancellation races,
expiry release, late approval, failed payment, and POS regression.

## Explicit non-goals

- No Klap API format or authentication header is assumed.
- No Klap SDK or payment route is added in this planning phase.
- No production or remote Supabase migration is executed. Phase 1 has been
  executed only against the isolated local stack for staging validation.
- No production order, inventory, promotion, or POS data is modified.
