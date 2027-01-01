# Hanami hosted staging deployment plan

Status: **prepared, not deployed**. This plan targets a separate hosted Supabase
staging project and a Vercel Preview deployment. It does not authorize
production changes, paid resources, real payments, or production Klap keys.

## Readiness

Ready locally:

- Klap sandbox checkout, authenticated webhooks, approval/rejection, unknown
  outcomes, idempotency, expiration and fulfillment were accepted locally.
- The Klap adapter is server-only and rejects production execution and
  non-sandbox API hosts.
- RBAC uses \`public.admin_users\`; \`admin\` and \`pos\` are distinct roles.
- Synthetic fixtures are in [supabase/seed.sql](./supabase/seed.sql).
- The approved-expired-reservation fix is in
  [20261216000200_allow_approved_expired_reservation_fulfillment.sql](./supabase/migrations/20261216000200_allow_approved_expired_reservation_fulfillment.sql).

Manual gates:

1. Create a separate hosted Supabase staging project.
2. Create confirmed staging Auth users and map only their UUIDs to roles.
4. Install and monitor reservation expiration scheduling.
5. Implement a real Klap refund adapter; the current compensation RPC restores
   inventory but does not issue a provider refund.

## Migration sequence

Consolidate the migration history in this order:

1. \`supabase/migrations/00000000000000_remote_public_baseline.sql\`
2. \`supabase/migrations/20261215000100_customer_contact_policy.sql\`
3. \`supabase/migrations/20261216000010_verify_baseline_rbac.sql\`
4. \`supabase/migrations/20261216000100_phase1_payment_infrastructure.sql\`
5. \`supabase/migrations/20261216000200_allow_approved_expired_reservation_fulfillment.sql\`

The baseline must be first. The RBAC file is an assertion-only parity check
because the baseline already contains \`public.admin_users\`. Phase 1 is now a
canonical ordered migration. Review \`SECURITY DEFINER\` functions, overloads,
grants, triggers, indexes, lock ordering and rollback guards before applying
to hosted staging.

\`\`\`powershell
npx supabase migration list --local
npx supabase db lint --local
\`\`\`

Do not use \`supabase db push --remote\` or \`supabase db reset --remote\`.

## Clean initialization and synthetic seed

Run only against the disposable local stack or the dedicated hosted staging
project after migration consolidation:

\`\`\`powershell
npx supabase start
npx supabase db reset --local
npx supabase db lint --local
npx supabase db push --local
npx supabase db query --local --file supabase/seed.sql
npx supabase gen types typescript --local | Out-File -Encoding utf8 supabase/database.types.ts
\`\`\`

The seed contains synthetic locations, products, inventory, customers and a
promotion. It never creates Auth users or stores credentials.

For hosted staging, first verify the project reference, then run:

\`\`\`powershell
npx supabase link --project-ref <HOSTED_STAGING_PROJECT_REF>
npx supabase db push --linked
npx supabase db lint --linked
\`\`\`

## Secure Auth and role provisioning

Create accounts through Supabase Auth Dashboard or a protected Admin API. Use
operator-supplied passwords interactively; never place passwords in SQL, seed
files, Vercel variables or Git.

After confirming each Auth UUID, run in the staging SQL editor:

\`\`\`sql
insert into public.admin_users (user_id, role, active)
values ('<CONFIRMED_AUTH_UUID>', 'admin', true)
on conflict (user_id) do update
set role = excluded.role, active = true;

insert into public.admin_users (user_id, role, active)
values ('<CONFIRMED_POS_AUTH_UUID>', 'pos', true)
on conflict (user_id) do update
set role = excluded.role, active = true;

select role, active, count(*)
from public.admin_users
group by role, active;
\`\`\`

The authenticated local POS employee regression test passed with a synthetic
\`pos\` user: dynamic locations/products were readable, POS input validation
was reached, and admin-only orders returned 401. The synthetic account and role
row were removed. Repeat this test with a newly provisioned hosted-staging
employee before accepting the Preview deployment.

## Vercel Preview environment

Configure these in the Vercel **Preview** environment for the staging branch:

\`\`\`text
NEXT_PUBLIC_SUPABASE_URL=https://<hosted-staging-ref>.supabase.co
NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=<staging-publishable-key>
SUPABASE_SECRET_KEY=<staging-server-secret-key>
KLAP_API_KEY=<documented-sandbox-key>
KLAP_API_BASE_URL=https://api-pasarela-sandbox.mcdesaqa.cl
KLAP_WEBHOOK_BASE_URL=https://<stable-staging-webhook-host>
KLAP_RETURN_BASE_URL=https://<vercel-staging-host>
NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT=true
HANAMI_ENV=staging
KLAP_ENV=sandbox
HANAMI_RATE_LIMITING_ENABLED=true
\`\`\`

\`SUPABASE_SECRET_KEY\` and \`KLAP_API_KEY\` are server-only. Never use
\`NEXT_PUBLIC_\` for either. Do not copy local-only variables such as
\`HANAMI_LOCAL_STAGING_CHECKOUT\`, \`NEXT_PUBLIC_HANAMI_LOCAL_STAGING\` or
\`KLAP_GATEWAY_PORT\` into hosted staging. Preview must use the sandbox API host.
The centralized policy in [lib/runtime-config.ts](./lib/runtime-config.ts)
allows Preview with \`NODE_ENV=production\` only when \`HANAMI_ENV=staging\`,
\`KLAP_ENV=sandbox\`, \`VERCEL_ENV=preview\` and the exact sandbox origin are
used. Production Klap remains disabled and invalid or incomplete combinations
fail closed.

Optional durable limiter overrides use `HANAMI_RATE_LIMIT_<SCOPE>_LIMIT` and
`HANAMI_RATE_LIMIT_<SCOPE>_WINDOW_SECONDS`, where scopes are `CHECKOUT`,
`PUBLIC_ORDER_TRACKING`, `PROMOTION_APPLY`, `ADMIN_LOGIN`, `ADMIN_SENSITIVE`
and `WEBHOOK_INVALID`. Defaults are defined server-side in
[lib/rate-limit.ts](./lib/rate-limit.ts); the Supabase secret key is used only
as an HMAC salt and is never sent to the browser.

## Automatic reservation expiration

The database exposes \`public.expire_order_reservations()\`. The idempotent
hosted setup in
[`supabase/hosted/expire_order_reservations.sql`](./supabase/hosted/expire_order_reservations.sql)
configures expiration, rate-limit cleanup and internal reconciliation
maintenance through Supabase \`pg_cron\`. It has not been executed remotely.

\`\`\`sql
select cron.schedule(
  'hanami-expire-reservations',
  '* * * * *',
  $$select public.expire_order_reservations();$$
);

select jobid, jobname, schedule, active
from cron.job
where jobname = 'hanami-expire-reservations';

select * from cron.job_run_details
where jobid = (select jobid from cron.job
               where jobname = 'hanami-expire-reservations')
order by start_time desc limit 20;
\`\`\`

Enable the extension and run this only through a privileged hosted-staging
operator session. The worker must release unpaid pending reservations only;
approved payments remain fulfillable under the tested trigger policy.

Verify all three jobs and their execution history with:

\`\`\`sql
select jobid, jobname, schedule, active
from cron.job
where jobname in ('hanami-expire-reservations','hanami-clean-rate-limits',
                  'hanami-reconcile-maintenance');

select j.jobname, r.status, r.start_time, r.end_time, r.return_message
from cron.job j
join cron.job_run_details r on r.jobid=j.jobid
where j.jobname in ('hanami-expire-reservations','hanami-clean-rate-limits',
                    'hanami-reconcile-maintenance')
order by r.start_time desc limit 60;
\`\`\`

`hanami-reconcile-maintenance` only performs internal bookkeeping: it recovers
stale claims and escalates old cases. It never queries Klap and never approves
payments. Provider verification remains a manual evidence-based operation.

## Reconciliation, refunds and monitoring

Staging must exercise duplicate/out-of-order webhooks, amount mismatch, unknown
references, late approvals, cancellation after approval and exactly-once stock
release. Monitor payment events with \`needs_reconciliation\`, unknown payments,
overdue reservations and expiration-worker failures.

The current compensation workflow is not a provider refund. Production requires
a documented Klap refund contract, server-only refund route, audit record,
idempotency key and operator approval.

Vercel logs should retain only sanitized diagnostics: HTTP status, provider code,
truncated provider message, route and event status. Never log API keys,
authentication headers, full webhook bodies, customer contact data, card data or
cookies. The webhook ingress must forward only \`/api/webhooks/klap\` and return
404 for every other path.

## Phase 2A security audit

- Route handlers that use the Supabase server/secret client are trusted server
  boundaries. Public handlers validate location, cart contents, prices,
  quantities, promotions, payment references and callback amounts before
  calling narrowly scoped RPCs. The secret key is never placed in a
  `NEXT_PUBLIC_` variable or returned in an HTTP response.
- The baseline already contains the `admin_users` role model, RLS and required
  RPC grants. The RBAC parity migration asserts those objects instead of
  creating duplicate tables or policies. Admin and POS handlers use explicit
  role checks; dynamic locations uses the POS-or-admin check required by POS.
- `SECURITY DEFINER` functions, explicit `search_path`, RPC execute grants,
  RLS policies and PostgREST exposure remain hosted-staging review gates. No
  unreviewed remote migration was executed in this phase.
- Validation probes are the documented non-mutating exception. Confirmation
  and rejection notifications still require the authenticated Klap signature.
  Unknown references, amount mismatches, duplicate events and expired
  unreleased reservations cannot change payment or inventory state.
- Diagnostics retain only status, provider code, bounded provider message and
  event state. API keys, authentication headers, full bodies, customer data,
  cookies and card data are excluded.

## Phase 2B operational resilience

- [supabase/migrations/20261216000300_phase2b_operational_resilience.sql](./supabase/migrations/20261216000300_phase2b_operational_resilience.sql)
  adds atomic PostgreSQL rate-limit buckets, cleanup, reconciliation cases,
  worker claims with `SKIP LOCKED`, retry scheduling, escalation and audit
  history. It has not been applied remotely or to the current local database.
- Protected routes return HTTP 429 with `Retry-After`; limiter failures fail
  closed with HTTP 503 for protected application/admin routes. Valid Klap
  webhooks bypass the invalid-webhook limiter; invalid signature attempts are
  isolated and limited.
- [app/admin/reconciliation/page.tsx](./app/admin/reconciliation/page.tsx) is
  admin-only. Resolution records evidence but cannot approve payments or issue
  refunds. POS users cannot access it.
- Structured logs include bounded event names, correlation IDs and internal
  references only. Secrets, signatures, customer data and card data are not
  logged.
- The inherited public `SECURITY DEFINER` overload search paths are hardened
  to `public,pg_catalog`; negative privilege and RLS tests cover this change.
- The official Klap status/refund contracts remain unavailable in the reviewed
  public documentation. Unknown payments therefore use manual review, not an
  invented provider API.

### Phase 2B validation status

- Unit tests, TypeScript and lint are reproducible with `npm test`,
  `npx tsc --noEmit` and `npm run lint`.
- `npm run test:sql` (also exposed as `npm run test:security`) creates a
  separate disposable PostgreSQL database, loads the migration chain, runs
  Phase 1, Phase 2B, privilege/RLS and concurrent rate-limit tests, then drops
  that database. It never resets the existing local staging database.
- CI runs the same disposable SQL runner after starting Supabase locally in
  the job. It does not deploy, migrate a remote project or create external
  resources.

### Phase 2B QA validation — 2026-12-16

- **PASS:** Docker Desktop 4.101.0 / Engine 29.10.1 available. The global
  Supabase CLI is not on `PATH`; validation used the existing Docker PostgreSQL
  container and the repository runner.
- **PASS:** `npm run test:sql` and `npm run test:security` both created only
  `hanami_phase2b_ci`, loaded the complete migration chain in order, executed
  Phase 1, Phase 2B, privilege/RLS and real multi-process rate-limit tests, and
  removed the disposable database. No `supabase db reset` or `supabase stop`
  was executed.
- **PASS:** `npm test`, `npx tsc --noEmit`, `npm run lint`, `npm run build` and
  `git diff --check` completed successfully. Lint reports 22 existing warnings
  and no errors.
- **PASS:** local read-only invariants before/after validation were unchanged:
  order #8 remained `completed / approved / committed`, total 2200; counts
  remained orders 8, payments 9, payment events 4, inventory 4 and inventory
  movements 9.
- **PASS:** authentication now rate-limits the effective server-side login
  handler; omitting a preflight request cannot bypass the limiter.
- **NOT TESTED:** direct HTTP PostgREST access against a separately deployed
  disposable Supabase stack. SQL privilege assertions passed, but the runner
  does not attach PostgREST to its disposable database.
- **PASS:** the hosted SQL configuration now schedules reservation expiration,
  rate-limit cleanup and reconciliation maintenance with idempotent job names.
  It remains unapplied until Hosted Staging is intentionally created.
- **NOT TESTED:** hosted `cron.job` and `cron.job_run_details`; local Postgres
  does not include pg_cron.

### Phase 2C authentication boundary

- **PASS:** the effective Hanami login route applies `admin_login` limiting
  before authentication and validates roles server-side.
- **PASS:** direct Supabase Auth access with the publishable key was confirmed
  locally using synthetic invalid credentials; it returned HTTP 400. This is
  an intentional public Auth boundary, so Hanami rate limiting cannot prevent
  direct Auth traffic outside the application route.
- **PASS:** local Auth config provides native `sign_in_sign_ups=30` per
  five-minute interval per IP and token refresh limiting. CAPTCHA is not
  enabled in the current config.
- **PRODUCTION BLOCKER:** confirm Hosted Auth native limits, enable an approved
  CAPTCHA policy if required by abuse testing, and verify session/cookie
  settings before production. Staging may proceed with this explicitly tested
  limitation.

### Ordered Hosted Staging checklist

1. **STAGING BLOCKER:** create a separate Supabase Hosted project and record
   project reference, region and dashboard identity.
2. **STAGING BLOCKER:** confirm the project identity twice before SQL changes.
3. **STAGING BLOCKER:** apply the migration chain in repository order and record
   migration output.
4. **STAGING BLOCKER:** create synthetic Auth users and map UUIDs explicitly in
   `admin_users`; verify admin/POS separation.
5. **STAGING BLOCKER:** enable/configure pg_cron and run the hosted scheduler
   SQL; verify `cron.job` and `cron.job_run_details`.
6. **STAGING BLOCKER:** configure Vercel Preview server-only secrets and keep
   Klap in Sandbox.
7. **STAGING BLOCKER:** connect the existing Klap Sandbox integration without
   changing its contract or enabling production.
8. **STAGING BLOCKER:** exercise PostgREST HTTP reads/writes with anon,
   authenticated, POS and admin sessions; confirm denied financial access.
9. **STAGING BLOCKER:** execute disposable SQL, security regression and E2E
   checkout/webhook/reconciliation tests against staging fixtures.
10. **PRODUCTION BLOCKER:** obtain official Klap status/refund contracts,
    production credential separation, backup/restore evidence, alert ownership,
    rate-limit/CAPTCHA policy and rollback approval.

## Git and secret review

\`\`\`powershell
git status --short
git diff --check
git grep -n -I -E 'KLAP_API_KEY=|SUPABASE_SECRET_KEY=|service_role|-----BEGIN|password[[:space:]]*=' -- . ':!package-lock.json'
git ls-files '.env*'
\`\`\`

Expected result: no tracked \`.env\` files and no credential literals. Review
untracked Markdown, SQL and log files too; \`.gitignore\` is not a substitute
for secret review.

## Deployment checklist and exact commands

- [ ] Hosted Supabase project is separate from production.
- [ ] RBAC and Phase 1 SQL have been consolidated into migrations.
- [ ] Staging Auth users are confirmed and explicitly role-mapped.
- [ ] Sandbox key is stored only in Vercel Preview secrets.
- [ ] Stable HTTPS webhook host is restricted to the Klap webhook path.
- [ ] Expiration scheduler is installed and monitored.
- [ ] Refund limitation is accepted for staging or the adapter is complete.
- [ ] Git secret scan is clean.

\`\`\`powershell
npx vercel login
npx vercel link
npx vercel env add NEXT_PUBLIC_SUPABASE_URL preview
npx vercel env add NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY preview
npx vercel env add SUPABASE_SECRET_KEY preview
npx vercel env add KLAP_API_KEY preview
npx vercel env add KLAP_API_BASE_URL preview
npx vercel env add KLAP_WEBHOOK_BASE_URL preview
npx vercel env add KLAP_RETURN_BASE_URL preview
npx vercel env add NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT preview
npx vercel deploy
\`\`\`

Supply values interactively or from an approved secret manager, not shell
history or source files. After deployment:

\`\`\`powershell
npm ci
npx tsc --noEmit
npm run lint
npm run build
npx vercel logs <PREVIEW_URL>
\`\`\`

Then smoke-test RBAC, dynamic locations, synthetic POS, sandbox checkout,
validation/confirmation/rejection webhooks, admin fulfillment and confirmation.

## Rollback

1. Disable the Preview alias or promote the previous known-good deployment.
2. Preserve payment events and unknown outcomes for reconciliation.
3. Disable webhook ingress only after checking for in-flight events.
4. If a migration fails before commit, correct it and rerun on the disposable
   staging project; never reset a hosted database containing test transactions.
5. Use a reviewed forward rollback migration for an applied change. Do not edit
   migration history or manually approve payments.

Production remains blocked until production credential separation, migration dry
run, scheduled expiration, reconciliation, refunds, monitoring, backups, alert
ownership and rollback testing are approved.

## Hosted-staging preparation results

### Phase 2A environment-isolation results

- **Runtime policy:** PASS in [lib/runtime-config.ts](./lib/runtime-config.ts)
  and [lib/runtime-config.test.mjs](./lib/runtime-config.test.mjs). It separates
  `NODE_ENV` from commercial/payment environment, permits staging sandbox in
  compiled production mode, rejects production Klap, rejects wrong hosts and
  rejects incomplete or ambiguous configuration.
- **Klap integration:** PASS by static review and TypeScript validation. API
  credentials, webhook signature verification and callback URLs now use the
  centralized policy; existing idempotency, amount, provider-reference,
  unknown/late-approval and atomic fulfillment paths remain unchanged.
- **Security scope:** No confirmed service-role/RLS/RBAC regression was changed
  in this phase. Public handlers remain tightly validated server boundaries.
  No refund endpoint is implemented because Klap's public documentation does
  not specify its authenticated contract.
- **Rate limiting design:** Before hosted staging, protect order creation,
  promotion application, privacy requests, admin login and admin mutations with
  a distributed edge or durable-store limiter. Do not use process memory.
  Webhooks must retain signature/idempotency handling and use bounded request
  bodies rather than a naive limiter that drops legitimate provider retries.

The following work was executed without touching the current staging database:

- **Migration chain:** PASS. A disposable database loaded the baseline,
  customer-contact policy, RBAC parity assertion, canonical Phase 1 migration
  and approved-expired-reservation fix in order. The baseline already contains
  `public.admin_users`, its role constraint, keys, self-read policy and grants;
  no duplicate RBAC table was created.
- **Clean seed:** PASS. `supabase/seed.sql` loaded the synthetic catalog,
  inventory, customers and promotion.
- **Database regression suite:** PASS. `KLAP_PHASE1_STAGING_TESTS.sql` passed
  on the clean database and rolled back its fixtures.
- **Expiration worker:** PASS for the worker function: the clean database
  executed `public.expire_order_reservations()` successfully. Local Postgres
  does not include `pg_cron`, so actual scheduler execution remains a hosted
  Supabase gate. The install SQL is at
  [`supabase/hosted/expire_order_reservations.sql`](./supabase/hosted/expire_order_reservations.sql).
- **Authenticated POS employee test:** PASS. A synthetic local `pos` Auth
  account retrieved dynamic locations/products and reached POS input validation;
  admin-only orders returned 401. The synthetic account and role row were
  removed after the test; no POS order was created.
- **Current staging preservation:** PASS. The existing database still has 8
  orders and 9 payments; order #8 remains completed, approved and committed.

### Klap refund research

Official Klap documentation advertises total and partial refunds, but the public
developer pages reviewed do not publish a refund endpoint, request schema,
authentication contract or idempotency contract. The webhook documentation only
describes automatic reversal when webhook requirements are not met. Therefore
Hanami does not claim refund support and must not simulate a successful refund.
Obtain the authenticated refund API contract from Klap before implementing it:

- [Klap developer home](https://developers.klap.cl/)
- [Klap webhooks](https://developers.klap.cl/webhooks)
- [Klap test data](https://developers.klap.cl/datos-de-prueba)

This remains a manual blocker for production readiness and a hosted-staging
refund test.

The current Phase 3A candidate procedure is maintained in
[HOSTED_STAGING_CANDIDATE_CHECKLIST.md](./HOSTED_STAGING_CANDIDATE_CHECKLIST.md).
