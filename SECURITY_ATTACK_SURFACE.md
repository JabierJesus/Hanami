# Hanami Security Attack Surface

Assessment basis: source tree at `f2d8b6f`, local migrations after the required version-conflict correction, and read-only Supabase migration metadata for staging project `qxrqxkoxmyqptdzieyle`. No hosted migration, production change, live payment, or destructive security test was performed.

## Trust boundaries

| Boundary | Inputs | Privileged operation |
|---|---|---|
| Customer browser -> Next.js | URL, headers, JSON bodies, cookies, cart data | Public product, promotion, order, tracking, privacy and wholesale requests |
| Employee browser -> Next.js | Authenticated Supabase session and request data | Admin/POS route handlers and administrative mutations |
| Next.js -> Supabase | Server-side secret key and RPC/table calls | Reads and business mutations; this boundary bypasses ordinary RLS and relies on handler validation |
| Klap -> webhook | Provider request, reference, provider ID, `Apikey` | Payment confirmation/rejection and reconciliation state transitions |
| Next.js -> Resend | Server-side API key and validated wholesale data | Email delivery |
| Build/deployment -> runtime | Environment variables and Vercel deployment context | Supabase, Klap, Resend and deployment-protection access |

## Public pages

`/`, `/menu`, `/pedido`, `/checkout`, `/confirmacion`, `/nosotros`, `/como-llegar`, `/contacto`, `/por-mayor`, `/privacidad`, and `/recarga`.

## Public API endpoints

`GET /api/health`; `GET /api/products`; `POST /api/orders`; `GET /api/orders/[orderId]`; `POST /api/promotions/apply`; `POST /api/privacy/requests`; `POST /api/wholesale/inquiries`; and `POST /api/webhooks/klap` validation/confirmation/rejection routes.

## Authenticated API endpoints

`/api/admin/auth/login`; `/api/admin/attempt`; `/api/admin/categories`; `/api/admin/customers`; `/api/admin/employees`; `/api/admin/inventory`; `/api/admin/inventory/movements`; `/api/admin/locations`; `/api/admin/loyalty`; `/api/admin/orders`; `/api/admin/orders/status`; `/api/admin/pos`; `/api/admin/products`; `/api/admin/promotions`; and `/api/admin/reconciliation`.

The proxy gates `/admin/pos` to `admin` or `pos` and other `/admin` pages to `admin` (`proxy.ts:65-91`). Route handlers also call `requireAdmin()`/`requirePos()`, but the role check does not currently enforce employee location assignments (`lib/admin-auth.ts:10-23`, `lib/admin-role.ts:24-43`).

## Database surface

The baseline and hardening migrations define customers, products, categories, product-brand visibility, locations, inventory, inventory movements, orders, order items, payments, payment events, promotions, admin memberships, privacy requests, and operational resilience tables. Prepared local migrations additionally define `pos_transaction_attempts`, `employee_locations`, `employee_audit`, `loyalty_programs`, `customer_loyalty`, and `loyalty_events`.

Database functions/RPCs include order creation, POS order creation, promotion application, inventory adjustment, cancellation/refund-related operations, payment event recording, payment transitions, order reservation expiration, and the prepared loyalty functions. The internal-operations migration creates `SECURITY DEFINER` loyalty functions with an explicit `search_path` (`supabase/migrations/20270101000500_internal_operations.sql:42-78`); their authorization and caller grants require the review items in `SECURITY_AUDIT.md`.

RLS is enabled in the baseline/hardening migrations and on the prepared operational tables. The hardening migration revokes broad privileges and grants narrowly selected access (`supabase/migrations/20261216000400_harden_legacy_database_privileges.sql:5-34,135-139`). Effective hosted policy/function state must continue to be verified from the database, not inferred from client behavior.

## Storage, jobs, and integrations

No application file-upload or storage-object surface was found. Scheduled reservation-expiration SQL exists in the repository and references hosted job installation; job ownership, schedule, and failure alerting are configuration-dependent and were not changed. External integrations are Supabase Auth/PostgREST, Klap payment webhooks/provider calls, Resend email, and Vercel deployment protection. No actual secret value was printed or included in this report.

## Sensitive environment variables

Server-only values include `SUPABASE_SECRET_KEY`, Klap credentials/signing material, Resend credentials, and the Vercel automation bypass secret. Public Supabase URL/publishable key values are expected client configuration. The tracked tree contains `.env.example` only; ignored environment files and provider secret stores were not enumerated. The bypass secret must never be used as a production application credential.

## Supply chain

The application uses Next.js 16, React 19, Supabase SSR/client libraries, Resend, Playwright, and the project lockfile. `npm audit --json` reported four transitive vulnerability advisories involving `js-yaml` (high), `@isaacs/nonrecursive-glob-match` (moderate), `minimatch` (moderate), and `semver` (moderate). See `SECURITY_AUDIT.md` for release treatment.

