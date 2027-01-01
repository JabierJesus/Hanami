# Hanami project context

Last reviewed: 2026-12-02

## Technology and repository shape

- Next.js `16.3.3` App Router, React `19.2.8`, TypeScript 5, Tailwind CSS 4.
- Supabase JS and `@supabase/ssr` are used for data access and authentication.
- No Supabase migrations, generated database types, tests, or payment SDKs are
  present in the repository.
- Environment variables currently referenced are
  `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, and the
  server-only `SUPABASE_SECRET_KEY`.

## Implemented areas

### Storefront

- Home page with promotional carousel and branded content.
- Menu page with two hard-coded pickup locations, live product/inventory loading,
  category grouping, stock filtering, and a Mirador-specific Mote grouping.
- Client-side cart with per-location selection, quantity limits based on the
  latest displayed stock, optional product options, and empty/cart pages.
- Checkout collects name, phone, optional email and birthday, marketing consent,
  pickup location, promotion code, and payment method.
- Confirmation page polls order tracking and displays order status.
- Informational pages include about, directions, refill/container information,
  and privacy requests.

### Orders and promotions

- `POST /api/orders` validates basic request shape and field lengths, validates
  the location, upserts a customer by phone, and calls `create_online_order`.
- The database RPC is documented in code as revalidating products, prices,
  stock, promotions, and total.
- Online payment method values currently are `tarjeta` and `transferencia`.
- `POST /api/promotions/apply` delegates promotion rules to `apply_promotion`.
- The checkout revalidates a selected promotion immediately before order creation.
- `GET /api/orders/[orderId]` returns limited order details for 48 hours.

### Admin dashboard

- Supabase password login at `/admin/login`.
- `proxy.ts` redirects unauthenticated `/admin/*` requests to login and redirects
  authenticated users away from login.
- Admin pages: dashboard, orders, POS, inventory, products, and promotions.
- Admin APIs support order listing/status transitions, POS orders, product and
  category management, inventory/stock adjustments and movement history,
  promotion management, and customer search/creation.
- Order status transitions are constrained in the route handler; cancellation
  uses `cancel_order` to restore inventory transactionally.

## Data access model

There are three Supabase client patterns:

1. Browser client (`lib/supabase/client.ts`) for auth actions such as login and
   logout.
2. SSR client (`lib/supabase/server.ts`) for reading claims/cookies in
   `requireAdmin()` and `proxy.ts`.
3. A module-level service client (`lib/supabase-server.ts`) using
   `SUPABASE_SECRET_KEY` for server-side database reads, writes, and RPCs.

The third client is used by both public and admin Route Handlers. The database
functions currently relied upon include `create_online_order`,
`create_pos_order`, `apply_promotion`, `adjust_inventory`, and `cancel_order`.

## Klap readiness assessment

Klap is not integrated. There is no Klap package, API route, webhook route,
provider configuration, payment status model in application code, or payment
confirmation state in the checkout flow. The existing flow submits directly to
`/api/orders`, creates the order, clears the cart, and routes to confirmation.

Before implementation, establish with the Klap account/API documentation:

- supported Chilean currency/amount units and whether Apple Pay, Google Pay,
  and cards are available through the same checkout/session;
- hosted checkout versus embedded elements and the browser SDK requirements;
- payment intent creation, return/cancel behavior, webhook signing, retries,
  refunds, chargebacks, and idempotency;
- whether Klap provides a stable payment/reference ID suitable for orders;
- required Supabase schema changes for payment status, provider ID, and audit
  timestamps.

The target lifecycle should be designed around payment state transitions, for
example: `pending_payment` -> `paid` or `payment_failed`, with fulfillment and
inventory release rules defined for timeout, cancellation, refund, and webhook
replay. A browser redirect alone must not mark an order paid.

## Findings and risks

### High priority

1. **No provider payment confirmation.** The current `tarjeta` option is only a
   label passed to the order RPC. Orders can be created without a card payment.
2. **Admin role boundary is incomplete.** `requireAdmin()` checks for Supabase
   claims but does not check a role, user allowlist, or server-side admin table.
   Any authenticated Supabase user may be treated as an administrator unless the
   database/RLS layer independently prevents it.
3. **Secret-key public endpoints.** Public menu, promotion, order creation, and
   tracking routes use the service key. This makes route-level validation and RPC
   permissions critical and should be reviewed against RLS and function security.

### Medium priority

4. **Abuse and duplicate-order controls are not visible.** Public order and
   promotion endpoints have no rate limiting, CAPTCHA/abuse control, or
   idempotency key. Customer lookup/create can also race on repeated submissions.
5. **Tracking authorization.** An order UUID is the tracking credential for 48
   hours. UUIDs are difficult to guess, but a dedicated random tracking token
   would reduce exposure if an ID leaks.
6. **Database contract visibility.** The repository does not contain migrations
   or generated types, so RPC behavior, RLS, uniqueness, and payment-related
   schema cannot be verified locally.

### Incomplete or operational gaps

- Klap/Apple Pay/Google Pay/card flow, webhook reconciliation, refund handling,
  and payment failure UX are absent.
- No automated tests are present; current verification is lint/build only.
- Product/location IDs are duplicated in client pages and checkout rather than
  loaded from a shared typed source.
- The UI and source files show mojibake in several Spanish strings and emoji
  (for example `MÃ©todo`), which should be addressed separately from payment
  work.
- The cart exists only in React memory, so a refresh loses the pending order.
- The repository does not expose deployment configuration, observability,
  webhook replay tooling, or background reconciliation jobs.

## Read-only security and architecture audit

Audit date: 2026-12-02. Evidence came from the repository and the connected
read-only Supabase MCP project. No application code, permissions, or database
schema were changed.

### Critical findings

No confirmed critical vulnerability was established by this read-only audit.

The payment architecture is not safe to enable yet, but this is currently an
incomplete capability rather than an existing Klap exploit: there is no Klap
integration, payment webhook, payment-status column, or provider identifier.

### High-severity findings

1. **Confirmed: administrative authorization is authentication-only.**
   [`lib/admin-auth.ts`](./lib/admin-auth.ts) returns `authorized: true` when
   `supabase.auth.getClaims()` returns claims. It does not check an admin role,
   allowlist, organization membership, or admin table. The same guard protects
   admin APIs and POS creation. The exploitability depends on whether a
   non-admin Supabase account can exist or be created, but the missing
   authorization boundary is confirmed.

2. **Confirmed: server-side data access bypasses RLS.**
   [`lib/supabase-server.ts`](./lib/supabase-server.ts) constructs a module-level
   Supabase client with `SUPABASE_SECRET_KEY`. The live `service_role` has
   `rolbypassrls = true` and full table privileges for the audited order,
   customer, inventory, product, location, promotion, and movement tables. All
   audited public tables have RLS enabled but zero policies. This is an
   intentional server architecture, not proof of a current public data leak,
   but every public Route Handler becomes the effective authorization layer.

3. **Confirmed: online orders can be fulfilled without payment approval.**
   [`app/api/orders/route.ts`](./app/api/orders/route.ts) accepts `tarjeta` or
   `transferencia` and immediately calls `create_online_order`. The live RPC
   creates `status = 'pending'`, deducts inventory, records movements, and has
   no payment-status or Klap-reference input. The admin status route permits
   `pending -> preparing` without checking payment. This must be fixed before
   Klap card/Apple Pay/Google Pay orders are enabled.

### Medium-severity findings

4. **Confirmed: public execution of two SECURITY DEFINER promotion functions.**
   `apply_promotion(p_code text, p_cart jsonb, p_customer_id uuid,
   p_location_id uuid, p_channel text)` and
   `calculate_quantity_discount(p_promotion_id uuid, p_cart jsonb)` are
   executable by `anon` and `authenticated` (and therefore PUBLIC through the
   inherited grant). Both use `SECURITY DEFINER` with `search_path=public`.
   They were not observed to write data in this audit, but their public
   execution should remain deliberately limited to non-sensitive validation
   behavior and should be reviewed before exposing payment-related data.

5. **Confirmed: duplicate order submissions are not idempotent.**
   `create_online_order` accepts no idempotency key or payment-attempt ID and
   inserts a new order on each successful call. A browser double-submit,
   retry, or network ambiguity can create multiple orders and independently
   reserve stock/promotions while inventory remains available. The unique
   customer phone constraint prevents some duplicate customer rows but does not
   prevent duplicate orders.

6. **Confirmed: cancellation has no payment-state guard.**
   The live `cancel_order(uuid)` locks the order, rejects already-cancelled
   orders, restores inventory, removes promotion redemption, decrements usage,
   and marks the order cancelled. It recognizes pending, preparing, ready, and
   completed fulfillment states, but has no payment-status validation. A future
   payment approval and cancellation could therefore conflict until a separate
   payment state and atomic transition rules exist.

7. **Confirmed: fulfillment status update is not compare-and-set.**
   The admin status handler reads the current status, validates an allowed
   transition, then updates by `id` only. A concurrent request can change the
   order between the read and update, allowing a stale transition decision to
   overwrite newer state. Cancellation is more strongly protected inside its
   RPC, but non-cancellation transitions do not use an expected-status
   predicate or database transition function.

8. **Potential: SECURITY DEFINER hardening is incomplete beyond search path.**
   Audited SECURITY DEFINER functions are owned by `postgres` and use
   `search_path=public`; anonymous/authenticated/service roles cannot create
   objects in `public`. No direct search-path hijack was confirmed. Function
   body review, explicit schema qualification, ownership, and EXECUTE grants
   should still be part of the migration review because these functions bypass
   caller RLS.

### Low-severity findings and operational risks

9. **Potential: no visible rate limiting or abuse control.** Public order and
   promotion routes have input limits but no visible rate limit, CAPTCHA,
   replay control, or idempotency mechanism.

10. **Potential: no visible CSRF-specific control for cookie-authenticated admin
    mutations.** API routes validate claims, but the repository does not show an
    explicit CSRF token/origin check for admin POST/PATCH requests. Browser
    cookie defaults and deployment headers were not inspected, so exploitability
    is unconfirmed.

11. **Potential: public tracking uses the order UUID as its credential.** The
    tracking endpoint limits access to 48 hours, but no separate random tracking
    token is present. UUID guessing is difficult; exposure of a UUID would still
    permit limited order-status disclosure.

### RPC permission matrix

The live project was queried with `has_function_privilege`:

| RPC | anon | authenticated | service_role | SECURITY DEFINER | search path |
| --- | --- | --- | --- | --- | --- |
| `create_online_order` | no | no | yes | yes | `public` |
| `cancel_order` | no | no | yes | yes | `public` |
| `create_pos_order` (both overloads) | no | no | yes | yes | `public` |
| `adjust_inventory` | no | no | yes | yes | `public` |
| `record_inventory_movement` | no | no | yes | yes | `public` |
| `apply_promotion` | yes | yes | yes | yes | `public` |
| `calculate_quantity_discount` | yes | yes | yes | yes | `public` |

The `public` pseudo-role has no direct table privileges in the audited tables.
`anon` and `authenticated` have table grants, but RLS is enabled with no
policies, so direct table access is not the application’s intended data path.
The service role bypasses RLS and is used by the Route Handlers.

### Transaction and payment conclusions

- `create_online_order`, `create_pos_order`, and `adjust_inventory` use row
  locks where stock is read/changed. `create_online_order` locks the promotion
  row and rechecks usage before reserving it. This is a confirmed positive for
  stock/promotion transaction safety within each RPC.
- `cancel_order` uses `FOR UPDATE` and compensates inventory/promotion effects;
  this is a confirmed positive for duplicate cancellation handling.
- No advisory locks, payment status, provider ID, idempotency key, or payment
  approval check were found in the audited order functions.
- A Klap webhook/approval path must use a database-side atomic transition that
  locks the order/payment attempt and rejects cancelled, expired, duplicate, or
  amount-mismatched approvals.

### Audit limitations

- This audit did not attempt to impersonate roles, call RPCs with live customer
  data, or execute mutating SQL.
- It did not inspect deployment headers, Supabase Auth provider settings, or
  whether self-signup is enabled.
- `service_role` was identified from live database role metadata; the actual
  secret value was never read or printed.

## Admin authorization implementation

Implemented after the `admin_users` migration was manually executed and the
existing administrator was seeded as one active `admin` row.

- [`lib/admin-role.ts`](./lib/admin-role.ts) provides the request-agnostic
  role check, while [`lib/admin-auth.ts`](./lib/admin-auth.ts) provides
  centralized `requireRole()`, `requireAdmin()`, and `requirePos()` wrappers.
- Authorization requires both a valid Supabase session claim and an active row
  in `public.admin_users`. User-editable Auth metadata is not consulted.
- [`proxy.ts`](./proxy.ts) now enforces roles for `/admin/*` pages. `admin` can
  access the dashboard; `admin` and `pos` can access `/admin/pos`; unauthorized
  authenticated users are redirected to the storefront and unauthenticated
  users are redirected to login.
- All admin APIs retain `requireAdmin()`. The POS API uses `requirePos()`.
- POS users can use the product read endpoint and customer search/create routes
  needed by the POS screen. Product mutations and all other admin operations
  remain restricted to `admin`.
- Existing administrator access is preserved by the seeded `admin` role.
- The secret/service-role Supabase client remains server-only and is not used to
  infer the caller’s role.

### Verification status

- `npx tsc --noEmit`: passed.
- `npm run build`: passed.
- `npm run lint`: baseline failure, 13 existing errors and 21 warnings; no
  authorization-file lint errors were reported.
- Production deployment: not performed.

### Authorization redirect investigation

On 2026-12-03, the connected read-only Supabase project was checked after
`/admin` redirected to `/`. The local Supabase URL project reference and the
project-scoped MCP reference both resolve to the same project. The live
aggregate showed one Auth user but zero `admin_users` rows, zero active admin
rows, and zero Auth-ID matches. Therefore `requireAdmin()` correctly denied
access; the immediate cause was a missing seed in the project being used, not
an authorization bypass or RLS failure.

The request-bound proxy policy was also confirmed as an authenticated self-read
policy. A separate proxy correctness issue was fixed in code: when Supabase
refreshes cookies, refreshed cookies are now copied onto redirect responses.
This prevents a valid refreshed session from being lost during redirects, while
still denying users without an active `admin_users` row.

## Authorization issue resolution

The administrator seed issue investigated on 2026-12-03 is resolved. A fresh
read-only Supabase aggregate reports one active `admin` row, and the verified
administrator can access the dashboard. The original redirect was caused by a
missing `admin_users` seed in the connected project; authorization correctly
failed closed. No RLS bypass or authentication fallback was introduced.

## Safe next step

Before changing application behavior or Supabase, inspect the connected
Supabase schema/RPC definitions and Klap’s current API documentation together.
Then agree on the payment/order state model and migration plan. No database or
application functionality was changed as part of this audit; only this context
documentation and the project instructions were added.
