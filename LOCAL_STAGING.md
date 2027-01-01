# Hanami local Supabase staging

Status: local stack preparation complete; remote schema export is pending explicit
approval. Docker Desktop and Supabase CLI are installed, the local stack is
running, automatic project seeding is temporarily disabled, no remote schema has
been exported, and [KLAP_PHASE1_DATABASE_MIGRATION.sql](./KLAP_PHASE1_DATABASE_MIGRATION.sql)
has not been executed.

## Current findings

- The repository has no `supabase/` directory, migration history, generated
  database types, or schema snapshot.
- `.env.local` contains `NEXT_PUBLIC_SUPABASE_URL`,
  `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, and `SUPABASE_SECRET_KEY`. Values are
  intentionally not copied here.
- The application uses a browser publishable-key client and a server-only
  secret-key client. Neither should point at the local stack until validation.
- Docker Desktop and `supabase` both return “command not found”.

## Required prerequisites

Install and start Docker Desktop, then install the Supabase CLI. Verify from a
new PowerShell session:

```powershell
docker version
docker compose version
npx supabase --version
```

The project currently has no Supabase CLI dependency. Installing it locally is
optional and must not add credentials:

```powershell
npm install --save-dev supabase
```

## Isolated initialization

After Docker Desktop is healthy:

```powershell
npx supabase init
npx supabase start
npx supabase status
```

`supabase init` is a local filesystem operation. The local stack must use
localhost URLs. Do not use values from `.env.local` for local tests.

Before running Next.js locally, use only the local values printed by the CLI in
an uncommitted PowerShell session:

```powershell
$env:NEXT_PUBLIC_SUPABASE_URL = 'http://127.0.0.1:54321'
$env:NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY = '<LOCAL_ANON_KEY_FROM_STATUS>'
$env:SUPABASE_SECRET_KEY = '<LOCAL_SERVICE_ROLE_KEY_FROM_STATUS>'
```

Never overwrite `.env.local` with local values and never use the remote secret
key against the local database.

## Remote schema-only export

The repository has no faithful baseline. After CLI installation, authenticate
and link locally using the Hanami project reference; these commands read the
remote schema and write only local files:

```powershell
npx supabase login
npx supabase link --project-ref <HANAMI_PROJECT_REF>
npx supabase db dump --remote --schema public --file supabase/remote_public_schema.sql
```

The dump is schema-only by default. Do not use `--data-only`, do not dump
`auth.users`, and do not copy `.env.local`. Review the output for public tables,
constraints, functions, triggers, grants, and RLS definitions before moving it
into a timestamped file under `supabase/migrations/`.

Do not place [KLAP_PHASE1_DATABASE_MIGRATION.sql](./KLAP_PHASE1_DATABASE_MIGRATION.sql)
there yet; Phase 1 remains a separate, manually reviewed migration.

## Synthetic staging data

[supabase/seed.sql](./supabase/seed.sql) contains disposable products,
inventory, locations, promotions, customers, and conditional role-directory
rows. It contains no real customer information, Auth records, secrets, or
remote identifiers. Review it against the exported schema before enabling it.

Local Auth users must be created separately through the local Auth dashboard or
local Admin API. The seed only maps those explicitly created local user IDs to
the `admin` and `pos` roles; it never inserts into `auth.users`.

## Validation sequence

After the reviewed baseline migration exists:

```powershell
npx supabase db reset
npx supabase status
npx supabase db lint
npx supabase gen types typescript --local | Out-File -Encoding utf8 supabase/database.types.ts
```

Then create two disposable local Auth users, apply the role-directory mapping,
and run:

```powershell
npx supabase db query --local --file supabase/seed.sql
npx supabase db query --local --file KLAP_PHASE1_STAGING_TESTS.sql
```

The Phase 1 migration is intentionally excluded. Run the staging tests against
the baseline only where they concern existing RPCs, and against a disposable
local copy after manually applying Phase 1 when payment infrastructure tests
are ready.

## Test classification

Executable in one transaction:

- idempotency replay and fingerprint conflict;
- rejected payment retry without inventory release;
- approval amount and state checks;
- duplicate verified-charge reconciliation;
- payment-event replay/conflict handling;
- paid cancellation versus explicit refund and compensation;
- expiration and orphaned reservation worker behavior;
- POS regression;
- privilege and overload catalog assertions.

Requires two real local database sessions:

- last-unit concurrent order creation;
- approval versus cancellation race;
- opposite cart ordering/deadlock test.

The session-by-session commands are documented at the end of
[KLAP_PHASE1_STAGING_TESTS.sql](./KLAP_PHASE1_STAGING_TESTS.sql). They require
fixture IDs substituted locally and are not run by this preparation step.

## Isolation checklist

1. `docker ps` shows only local Supabase containers.
2. `supabase status` reports localhost URLs.
3. The application environment points only to `127.0.0.1`.
4. No command includes the remote database URL or remote secret key.
5. Do not use `supabase db push --remote` or `supabase db reset --remote`.
6. `.env.local` remains ignored and unchanged.

Stop the local stack with:

```powershell
npx supabase stop
```

## Preparation run results (2026-12-03)

- Docker Engine 29.10.1 and Docker Compose v5.8.1 are reachable through the
  `desktop-linux` context. The Docker executable is installed but is not on the
  current PowerShell PATH, so its installed path was used temporarily.
- `npx supabase --version` reports 3.5.0.
- `supabase/config.jsonc` uses project ID `hanami`, local ports 54321-54324, and
  has automatic seeding disabled temporarily (`db.seed.enabled = false`).
- The standard local stack is running and `supabase status` reports
  `linked_project: null`.
- A read-only local query reached `127.0.0.1:54322`; PostgreSQL reported the
  expected internal Docker address and port 5432. The public schema has zero
  base tables, and `public.products` / `public.orders` do not exist because no
  baseline schema has been imported and the seed is disabled.
- `.env.local` was preserved unchanged. The ignored `.env.local.staging` file
  contains only disposable localhost values from the local CLI status.
- No remote migration execution, application deployment, customer-data export,
  or checkout enablement has occurred. Remote authentication, linking, and the
  approved public schema-only export were completed.

## Remote baseline and parity results (2026-12-03)

- The configured host resolves to project reference `iozoibwyirnuslbhmauf`, which
  the CLI verified as the active healthy `Hanami` project. The CLI link is local
  metadata only.
- `supabase/remote_public_schema.sql` was exported with `--remote --schema
  public`. It contains no top-level `INSERT` or `COPY` statements and no
  credential-like literals, URLs, API keys, tokens, or private-key blocks.
  Auth users, customer records, orders, and other transactional data were not
  exported.
- Remote and local public catalogs match: 16 tables, 16 routines, 53
  constraints, and 1 RLS policy. `supabase db diff --local --schema public`
  reports no schema changes after applying the baseline migration.
- Remote and local extensions match: `pg_stat_statements`, `pgcrypto`,
  `plpgsql`, `supabase_vault`, and `uuid-ossp`. Public policy compatibility
  depends on the standard local `auth` schema via `auth.uid()`.
- Synthetic fixtures loaded successfully: 2 locations, 2 categories, 2
  products, 4 inventory rows, 2 synthetic customers, and 1 promotion. Foreign
  key checks passed and there are zero orders/order items. No Auth users were
  created.
- `supabase db lint` reports existing baseline issues that require review before
  functional testing: `calculate_combo_discount` references missing
  `combo_calculation_groups`, and the legacy `create_product_with_inventory`
  overload references missing `products.category`. It also reports non-fatal
  shadowed/unused PL/pgSQL variable warnings.
- The Klap Phase 1 migration remains excluded and unexecuted. No remote write,
  migration push, deployment, or checkout enablement was performed.

## Phase 1 local execution and runtime validation (2026-12-03)

### Preconditions and restoreability

- Verified the active database target as `127.0.0.1:54322`; the Supabase API
  and staging environment remain on `127.0.0.1`. The remote project is linked
  only in local CLI metadata for approved read-only inspection.
- Confirmed `public.orders` was empty before migration execution.
- Reproducible restore sequence: `npx supabase db reset`, pipe
  `KLAP_PHASE1_DATABASE_MIGRATION.sql` to the local `supabase_db_hanami`
  container with `psql -v ON_ERROR_STOP=1`, then pipe `supabase/seed.sql` to
  the same local container. Automatic seed remains disabled in
  `supabase/config.jsonc`; fixtures are loaded explicitly after review.

### Migration execution

- **PASS (executed):** `KLAP_PHASE1_DATABASE_MIGRATION.sql` committed locally
  with `ON_ERROR_STOP=1` after the signature-capture and PL/pgSQL alias fixes.
- Verified locally: 20 public tables, 13 Phase 1 routines, 2 triggers, 1 RLS
  policy on the Phase 1 tables, payment/idempotency indexes, security-definer
  RPC permissions, and the four-row guarded RPC backup.
- The migration initially failed and rolled back because its backup query
  compared named `pg_get_function_identity_arguments()` output with type-only
  signatures. It was corrected to use canonical `regprocedure` signatures.
- Runtime then exposed ambiguous `p`/`o` SQL aliases in payment routines;
  aliases were renamed to `pay_row`/`ord_row`. No legacy RPCs were removed.

### Executed tests

- **PASS (executed):** `KLAP_PHASE1_STAGING_TESTS.sql` from a clean local
  baseline: serial staging tests and privilege/overload assertions passed.
- **PASS (executed, two independent PostgreSQL sessions):** last-unit online
  inventory race; one order succeeded, one failed, stock remained non-negative.
- **PASS (executed):** duplicate checkout replay; one order and one stock
  decrement, replay returned the original order.
- **PASS (executed, two sessions):** approval versus natural payment expiry;
  result was `late_approved` with reconciliation, order `expired`, reservation
  released, and stock restored.
- **PASS (executed):** duplicate verified provider charge; the later charge was
  retained as `late_approved` with `requires_reconciliation = true`.
- **PASS (executed, two sessions):** promotion usage limit race; one order was
  accepted, the second was rejected as exhausted, and usage remained 1.
- **PASS (executed, two sessions):** POS/online last-unit contention; one
  channel succeeded, the other failed for insufficient stock, with no negative
  inventory.
- **Not a product failure:** the first POS contention attempt used an ambiguous
  three-argument overload call. The valid four-argument call with `NULL::uuid`
  was then executed successfully as the contention test.

### Static checks and unresolved issues

- **Static/catalog checks:** public object counts, indexes, RLS flags, trigger
  names, RPC signatures, and ACLs were queried locally; these are not substitutes
  for the executed runtime tests above.
- **Lint unresolved:** `calculate_combo_discount` references missing
  `combo_calculation_groups`; `apply_promotion` can reach this routine for combo
  promotions, so combo-promotion behavior remains blocked.
- **Lint unresolved but unused by application:** the legacy text/category
  overload of `create_product_with_inventory` references missing
  `products.category`. The application calls the UUID/category-id overload, and
  no other public routine dependency was found. The legacy overload was not
  removed.
- Remaining lint output is warning-only for unused/shadowed variables and the
  intentionally ignored `p_total` parameter.
- The final local state contains synthetic fixtures but zero orders, order items,
  payments, payment events, and idempotency rows. The Klap migration has not
  been pushed remotely; the application is not deployed and production online
  checkout is not enabled. The localhost-only checkout harness is documented
  in the final hardening section below.

## Unknown payment outcomes and PostgREST validation (2026-12-03)

- Added provider-agnostic `payments.status = 'unknown'` for simulated timeout or
  network ambiguity, with `unknown_at`, `unknown_reason`, and mandatory
  reconciliation metadata. The reservation remains held.
- **PASS (executed):** the expanded staging SQL marks a payment unknown, proves
  a new payment attempt is rejected, then applies an explicit simulated
  definitive provider rejection and proves a deliberate retry is allowed.
  No Klap-specific request, response, header, or provider status was invented.
- `approve_payment` can accept an explicitly verified provider outcome for an
  unknown payment. If the order is still pending and its reservation is valid,
  the payment becomes ordinary `approved`; `late_approved` is reserved for
  expired, cancelled, duplicate-charge, or otherwise non-fulfillable outcomes.
  Unknown payments hold inventory only until the normal reservation/payment
  expiration worker releases it. They cannot be retried until provider-side
  verification or explicit reconciliation establishes a definitive result.
- **PASS (executed through local PostgREST):** the four-argument
  `/rest/v1/rpc/create_pos_order` call with `p_customer_id` succeeded.
- **PASS (executed through local PostgREST):** the three-argument call without
  `p_customer_id` succeeded after removing the four-argument default and
  recreating both overloads. The inserted rows had the expected POS payment
  methods and `payment_status = not_required`.
- Final local run: `db reset` + baseline + Phase 1 + explicit synthetic seed;
  expanded serial staging tests passed. `db lint` still reports only the
  pre-existing missing `combo_calculation_groups` relation and legacy missing
  `products.category` overload error, plus warnings documented above.

## Application integration and final local validation (2026-12-03)

- **PASS (executed):** `scripts/start-local-staging.ps1` fails closed unless
  `.env.local.staging` exists and all Supabase URLs/keys target
  `http://127.0.0.1:54321`. It starts Next on `127.0.0.1:3000`; no production
  checkout flag is enabled.
- **PASS (executed):** local-only Auth users were created for admin, POS,
  unauthorized, and inactive-role cases. Admin and POS role rows were inserted
  only in the local `admin_users` table; unauthorized has no role row and the
  inactive user is disabled.
- **PASS (executed):** the real admin login reached `/admin`, authorized admin
  API calls returned success, and unauthenticated `GET /api/admin/products`
  returned HTTP 401. The application POS route was exercised for `efectivo`,
  `tarjeta`, and `transferencia`; each returned a successful local order in the
  earlier clean local run. Direct PostgREST overload calls for both 3- and
  4-argument forms also passed.
- **PASS (executed):** the current online checkout route returns HTTP 503 while
  `ONLINE_CHECKOUT_ENABLED` is false. This is the intended fail-closed result;
  application-level checkout creation/idempotency cannot be exercised until a
  provider-neutral payment adapter is implemented. Direct local RPC tests did
  verify idempotent replay and server-side price calculation.
- **PASS (executed):** the guarded rollback ran against local-only data, removed
  Phase 1 objects and order columns, and a catalog query confirmed the tables
  and `payment_status` column were absent. Reapplying the migration, loading
  synthetic fixtures, and rerunning serial tests passed.
- **PASS (executed):** `npx tsc --noEmit` and `npm run build`.
- **PASS (superseded by final hardening):** `npm run lint` has zero errors and
  19 non-blocking warnings, all image optimization or dependency-array advice.
- **PASS (superseded by final hardening):** `npm audit --audit-level=high`
  reports zero vulnerabilities after compatible updates. No `--force` update
  was used.
- **Remaining application blockers:** combo promotions remain blocked by the
  missing `combo_calculation_groups` relation; production payment
  reconciliation/webhook behavior still requires a real provider design.

## Final Phase 1 security hardening and regression (2026-12-04)

### Dependency security

- The audit JSON identified direct `next@16.3.3` exposure plus transitive
  `cross-spawn`, `brace-expansion`, `minimatch`, `sharp`, `source-map-js`, and
  `zod` findings through ESLint/Next tooling.
- Updated `next` and `eslint-config-next` to the compatible `16.5.0` release,
  then ran non-force `npm audit fix` for the remaining compatible transitive
  updates. Final audit: **0 vulnerabilities**.

### Authorization matrix (independent local Auth sessions)

| Session | `/admin` page | `/admin/pos` page | Products API | Inventory API | POS API with invalid body |
|---|---:|---:|---:|---:|---:|
| Active admin | 200 | 200 | 200 | 400 validation | 400 validation |
| Active POS | redirect `/` | 200 | 200 | 401 | 400 validation |
| Unauthorized | redirect `/` | redirect `/` | 401 | 401 | 401 |
| Inactive admin row | redirect `/` | redirect `/` | 401 | 401 | 401 |
| Unauthorized with forged Auth metadata `role=admin` | redirect `/` | redirect `/` | 401 | 401 | 401 |

The matrix was executed against `127.0.0.1:3000` with separate login/logout
sessions. Page redirects are enforced by `proxy.ts`; API checks independently
enforce the same server-managed `admin_users` directory. The login redirect now
selects POS versus admin from that directory and never from Auth metadata.

### Local application checkout harness

- `dev:staging` sets `HANAMI_LOCAL_STAGING_CHECKOUT=true` only after validating
  `.env.local.staging` and a localhost Supabase URL. The route additionally
  requires non-production mode and an exact localhost Supabase URL, so ordinary
  development and production remain fail-closed.
- **PASS (actual HTTP):** `POST /api/orders` with a tampered client price and
  total returned a successful local order totaling the database price (1500),
  not the supplied price (1).
- **PASS (actual HTTP):** replaying the same idempotency key returned the same
  order with `replayed=true`; direct RPC tests also rejected same-key,
  different-fingerprint reuse.
- **PASS (actual local database):** the application order reserved exactly one
  inventory unit, and the Phase 1 payment/fulfillment trigger restrictions
  remained active. No payment provider was contacted.

### Concurrency and rollback

- **PASS (two independent PostgreSQL sessions):** latest migration revision,
  stock forced to one, concurrent online orders produced one success and one
  insufficient-stock failure; final stock was zero and never negative.
- **PASS:** guarded rollback removed Phase 1 objects on an empty local
  transaction set; catalog verification confirmed the tables and order columns
  were gone, then migration reapplication and serial tests passed.
- **PASS:** rollback refusal was executed with a local idempotency record and
  failed with `Rollback refused: transactional payment infrastructure records
  exist`; the test record was then removed.

### Promotion and obsolete RPC review

- `promotion_groups` and `promotion_group_products` exist, but
  `calculate_combo_discount(uuid,jsonb)` references the absent
  `combo_calculation_groups` relation. `apply_promotion` reaches this function
  for combo promotions. The existing schema does not establish whether the
  missing relation represents required quantities, bundle pricing, or another
  rule, so no business behavior was invented and no combo migration was applied.
- The legacy text/category `create_product_with_inventory` overload has no
  application or routine dependency and references the obsolete
  `products.category` shape. Both product-creation overloads are now callable
  only by `service_role`; browser roles cannot invoke them. POS overloads remain
  `service_role` only and were verified through PostgREST.

### Final quality gates

- **PASS:** `npx tsc --noEmit`
- **PASS:** `npm run build` with Next.js `16.5.0`
- **PASS:** `npm run lint` with zero errors; 19 non-blocking warnings remain.
- **PASS:** `npm audit --audit-level=high` with zero vulnerabilities.
- **PASS:** reset → baseline → latest Phase 1 migration → synthetic seed →
  serial staging tests. Remote Supabase was not modified.
