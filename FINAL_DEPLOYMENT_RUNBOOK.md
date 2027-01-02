# Hanami — First Operational Release Deployment Runbook

Authoritative deployment procedure for the first release with integrated Klap
and TUU payments disabled. This runbook is prepared only; it does not create a
production project, deploy code, change DNS, apply hosted migrations, or modify
production data.

## Release boundary

The release includes the Hanami and Mirador storefronts, administration,
employee management, inventory, CRM, loyalty configuration, reporting, POS
cash/transfer/manual-card workflows, and wholesale inquiries only when Resend is
configured.

The release does not include online provider checkout, Klap webhooks, TUU
terminal calls, provider-backed payment approval, or public registration. A
manual card entry in POS is an internal confirmation workflow, not payment
provider verification.

Two existing environments are explicitly out of scope for production:

- Supabase hosted staging reference `qxrqxkoxmyqptdzieyle`.
- The local `.vercel/project.json` project `hanami-staging` (`prj_td82YR36NKd88oVZdMxK6vN0UpOg`).

Create or select a dedicated production Supabase project and a dedicated
production Vercel project. Do not rename, repurpose, or attach production
domains to either staging project without a separate written approval.

## 1. Operator approvals and prerequisites

Before any production command is run, record these decisions in the change
ticket:

1. Approved production Supabase project reference, organization, region and
   dashboard URL.
2. Approved production Vercel project/team and Git branch or commit.
3. Canonical domains: `hanami.cl` and `moteconhuesillomirador.cl`, plus the
   decision for each `www` hostname.
4. Backup owner, restore owner, deployment owner and incident contact.
5. Approval of every required value in `BUSINESS_CONFIGURATION.md`.
6. Confirmation that this release has no online payments and no TUU terminal.

The repository does not contain a production Supabase reference, production
credentials, a Vercel production project, DNS access, a monitoring vendor, or
approved business values for the missing fields. No read-only production
inspection was attempted because no production target was supplied.

## 2. Repository and secret preflight

Run from a clean checkout of the approved release commit. These commands must
not print secret values:

```powershell
git status --short
git diff --check
git ls-files '.env*'
git grep -n -I -E 'SUPABASE_SECRET_KEY=|SUPABASE_ACCESS_TOKEN=|service_role|-----BEGIN|sk_live_|sb_secret_' -- . ':!package-lock.json'
npm audit --audit-level=moderate
npx tsc --noEmit
npm run lint
npm run build
```

The expected result is no tracked populated environment file or credential and
no dependency audit finding at the selected threshold. Treat any unexpected
result as a stop condition.

Never load `.env.local` for production. Never copy staging values from
`.env.hosted-staging.local`, `.env.local.staging`, `supabase/seed.sql`,
`supabase/hosted/seed_catalog_only.sql`, or
`supabase/hosted/seed_multibrand_catalog_only.sql`.

## 3. Create and verify production infrastructure

### Supabase

1. Create a new Supabase project dedicated to production, or obtain explicit
   written approval for an existing empty production project. Do not overwrite
   an existing database.
2. Record its project reference and region. Check the dashboard URL and
   `https://<approved-ref>.supabase.co` hostname before accepting any key.
3. Enable database backups/PITR according to the approved recovery objective.
4. Configure Auth email settings, the production site URL and approved redirect
   URLs only. Disable public signup; use invitations for employees.
5. Enable and verify MFA for administrator accounts where the selected Supabase
   plan and Auth configuration support the required policy.
6. Keep the publishable key public and store `SUPABASE_SECRET_KEY` only in the
   server-side Vercel Production environment. Do not put it in `NEXT_PUBLIC_*`.

### Vercel

1. Create or select a dedicated production project connected to this repository.
2. Do not use the existing `hanami-staging` project shown in `.vercel/project.json`.
3. Set Production environment variables only in the Vercel encrypted settings.
4. Keep Preview variables separate and pointed at staging. Review the target
   environment selector before saving each value.
5. Keep Deployment Protection enabled. Do not create or retain a bypass secret
   for this release. Rotate or revoke any obsolete or previously exposed Vercel
   bypass secret in every environment and secret store.
6. Configure Vercel project domains only after the DNS owner approves the
   canonical-host decision.

## 4. Production environment contract

Required Production values:

```text
HANAMI_ENV=production
VERCEL_ENV=production
KLAP_ENV=disabled
NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT=false
HANAMI_RATE_LIMITING_ENABLED=true
NEXT_PUBLIC_SUPABASE_URL=https://<approved-production-ref>.supabase.co
NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=<approved-production-publishable-key>
SUPABASE_SECRET_KEY=<approved-production-server-secret>
```

Optional wholesale values, only after the sender domain and monitored mailbox
are approved:

```text
RESEND_API_KEY=<server-only-secret>
WHOLESALE_EMAIL_FROM=<verified-sender>
WHOLESALE_EMAIL_TO=<monitored-mailbox>
```

CRM and email automation values are server-only. Keep all three sending
switches disabled until the operator approves a controlled Resend pilot.
Required names are:

HANAMI_MARKETING_SENDING_ENABLED=false
HANAMI_TRANSACTIONAL_EMAIL_ENABLED=false
HANAMI_EMAIL_PROVIDER=mock
RESEND_API_KEY=<server-only-secret>
RESEND_WEBHOOK_SECRET=<server-only-secret>
HANAMI_MARKETING_FROM=<verified-hanami-sender>
MIRADOR_MARKETING_FROM=<verified-mirador-sender>
HANAMI_EMAIL_FROM=<verified-hanami-transactional-sender>
MIRADOR_EMAIL_FROM=<verified-mirador-transactional-sender>
HANAMI_PUBLIC_BASE_URL=https://<hanami-production-domain>
MIRADOR_PUBLIC_BASE_URL=https://<mirador-production-domain>
HANAMI_MARKETING_CRON_SECRET=<server-only-secret>

Register POST /api/webhooks/resend in Resend and schedule an authenticated
POST /api/marketing/cron in America/Santiago. HANAMI_EMAIL_PROVIDER=mock is
for local previews only; real delivery requires verified domains, consent,
unsubscribe/suppression checks and webhook monitoring.

The following must be absent from Production for this release:

```text
KLAP_API_KEY
KLAP_API_BASE_URL
KLAP_WEBHOOK_BASE_URL
KLAP_RETURN_BASE_URL
VERCEL_AUTOMATION_BYPASS_SECRET
TUU credentials of any kind
NEXT_PUBLIC_* secrets
```

After saving variables, verify only names and non-secret metadata in the Vercel
dashboard. Confirm that the Supabase URL, `HANAMI_ENV`, `VERCEL_ENV`, and
`KLAP_ENV` describe the same environment. Do not echo a secret to a terminal or
log.

## 5. Database backup and isolated restore rehearsal

Before migration, confirm the backup/PITR setting and capture an encrypted
custom-format dump using an operator-only connection string entered for the
current process. Do not store it in Git, a `.env` file, shell history, or a
ticket.

```powershell
$securePassword = Read-Host 'Production database password' -AsSecureString
$passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
try {
  $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer)
  pg_dump --format=custom --no-owner --no-acl --file=hanami-pre-release-YYYYMMDD.dump --dbname=$env:DATABASE_URL
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
}
```

Restore only into a separate disposable recovery project or database first:

```powershell
$securePassword = Read-Host 'Restore database password' -AsSecureString
$passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
try {
  $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer)
  pg_restore --clean --if-exists --no-owner --dbname=$env:RESTORE_DATABASE_URL hanami-pre-release-YYYYMMDD.dump
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
}
```

Compare counts and stable hashes for customers, orders, order items, payments,
payment events, reservations, inventory and inventory movements. Run the
disposable SQL regression suite against the restored copy. Do not restore over
production as an experiment.

If the target already contains orders, stop before applying
`20261216000100_phase1_payment_infrastructure.sql`: that migration has an
intentional preflight for the baseline/empty-order condition. Do not bypass it,
repair migration history, or apply ad-hoc SQL. Obtain a reviewed forward
migration and a rollback plan before proceeding.

## 6. Migration identity, order and application

Verify the target project reference before linking. The exact canonical order is:

1. `supabase/migrations/00000000000000_remote_public_baseline.sql`
2. `supabase/migrations/20261215000100_customer_contact_policy.sql`
3. `supabase/migrations/20261216000010_verify_baseline_rbac.sql`
4. `supabase/migrations/20261216000100_phase1_payment_infrastructure.sql`
5. `supabase/migrations/20261216000200_allow_approved_expired_reservation_fulfillment.sql`
6. `supabase/migrations/20261216000300_phase2b_operational_resilience.sql`
7. `supabase/migrations/20261216000400_harden_legacy_database_privileges.sql`
8. `supabase/migrations/20270101000100_phase3d_multibrand.sql`
9. `supabase/migrations/20270101000200_payment_late_approval_status_correction.sql`
10. `supabase/migrations/20270101000300_tuu_terminal_foundation.sql` (foundation only; no activation)
11. `supabase/migrations/20270101000400_pos_transaction_attempts.sql`
12. `supabase/migrations/20270101000500_internal_operations.sql`
13. `supabase/migrations/20270101000600_security_remediation_contracts.sql`
14. `supabase/migrations/20270101000700_crm_marketing_automation.sql`
15. `supabase/migrations/20270101000800_loyalty_customer_access.sql`
16. `supabase/migrations/20270101000900_crm_pgcrypto_search_path.sql`

After the approved production reference is known, inspect remote history and
preview the push. `--remote=<ref>` is intentionally explicit so an accidental
link to staging is visible:

```powershell
$env:PROD_SUPABASE_REF = '<approved-production-project-ref>'
npx supabase migration list --remote=$env:PROD_SUPABASE_REF
npx supabase db push --remote=$env:PROD_SUPABASE_REF --dry-run
```

Compare every pending migration with the exact files above. An unexpected
remote migration, an applied file with a changed checksum, or a target that is
not the approved production reference is a hard stop. Only after the change
window approval:

```powershell
npx supabase db push --remote=$env:PROD_SUPABASE_REF
npx supabase migration list --remote=$env:PROD_SUPABASE_REF
```

Do not use `--include-seed`. Do not apply hosted staging seed files. Preserve
the existing migration history; a failed migration is recovered with a reviewed
forward change or provider restore, never by renaming or editing an applied
migration.

## 7. Initial production data and employees

After the migration succeeds and schema/RLS/grants are verified:

1. Create or verify real locations, addresses, hours, phone numbers, pickup
   availability and low-stock thresholds.
2. Load only the approved catalog, prices, photographs, product visibility,
   variations, promotions and starting inventory through the authorized admin
   workflow. Do not copy staging customers, orders, payments, reservations,
   Auth users, synthetic products or synthetic locations.
3. Invite the first administrator through Supabase Auth. The recipient sets a
   password through the secure invitation flow; no password belongs in this
   runbook or repository.
4. Add a second approved administrator, then create POS employees with explicit
   location assignments and least privilege.
5. Verify deactivation, location boundaries, final-administrator protection and
   clean-session sign-in using approved real accounts.
6. If loyalty is approved, configure its rule and reward but leave the program
   inactive until the business owner approves activation.

## 8. Scheduled jobs and monitoring

After migrations and after confirming the production project has `pg_cron`, run
`supabase/hosted/expire_order_reservations.sql` once in the approved production
SQL editor. This is operator-controlled configuration, not a migration. Verify:

- `hanami-expire-reservations` — every minute.
- `hanami-clean-rate-limits` — minute 15 of every hour.
- `hanami-reconcile-maintenance` — every five minutes.

Check `cron.job` and recent `cron.job_run_details` rows. Assign an owner and
alert path for application 5xx responses, failed jobs, reconciliation-required
payments, invalid webhook attempts, negative/insufficient inventory, invitation
compensation failures, wholesale delivery failures and backup failures.

Also schedule the CRM job POST /api/marketing/cron with the
HANAMI_MARKETING_CRON_SECRET Bearer token in America/Santiago. Monitor
POST /api/webhooks/resend for signature failures, replay duplicates and
bounce/complaint suppression. Keep marketing and transactional sending
disabled until the Resend configuration and a controlled pilot are approved.

The repository has no third-party error-reporting integration. The first release
can use Vercel deployment/runtime logs and Supabase logs, but an operator must
configure retention, access and alert ownership before launch.

## 9. Deployment, domains and minimal verification

After the database and environment gates pass, deploy the approved commit from
the dedicated production Vercel project. The deployment owner should use the
Vercel dashboard with the Production environment selected, or the equivalent
CLI command only after verifying the linked project:

```powershell
npx vercel --prod
```

Do not run that command until the operator has approved the production project.
Add the apex domains in Vercel, follow the displayed DNS records, and wait for
HTTPS issuance. Decide whether `www` redirects to the apex before changing DNS.
Never use an arbitrary `Host`, `Origin`, forwarded host, or callback URL to
select a brand.

From a clean browser session on both HTTPS domains, verify:

1. Hanami and Mirador resolve to the intended brand and no staging label or
   synthetic product/location is public.
2. `/api/health` returns a non-sensitive liveness response.
3. Catalog, pickup selection, cart and checkout display that online provider
   checkout is disabled; no Klap/TUU request is made.
4. Admin login uses secure cookies; anonymous admin/POS routes remain denied.
5. Origin checks, rate limits, no-store tracking responses and security headers
   are present.
6. POS cash, transfer and manual-card confirmation work for one approved test
   transaction, with reconciliation reviewed and no external payment call.
7. Scheduled jobs run successfully and logs contain no secrets or customer data
   beyond the approved operational minimum.

## 10. Rollback and recovery

For an application-only defect, stop traffic-sensitive changes, preserve logs and
use the Vercel deployment history to promote the last approved deployment. Do
not roll back the database independently of application compatibility.

For a migration failure, stop immediately and preserve the error and migration
history. Restore the isolated rehearsal copy for diagnosis. If production data
must be recovered, use the approved Supabase PITR/custom-backup procedure into
an isolated project first, compare financial and inventory hashes, and obtain
the incident owner’s approval before any cutover. Do not delete financial rows,
edit migration history, or restore over production during diagnosis.

After rollback, re-run the clean browser smoke checks, verify orders/payments/
inventory/inventory movements are unchanged except for explicitly approved
transactions, and record the incident and recovery decision.

## 11. Final deployment authorization checklist

- [ ] Dedicated production Supabase project and Vercel project confirmed.
- [ ] No staging project, credentials, synthetic data, bypass secret, Klap keys
      or TUU credentials are present in Production.
- [ ] Business configuration approved; missing assets and values supplied.
- [ ] Backup/PITR confirmed and isolated restore rehearsal passed.
- [ ] Migration order, target and dry run reviewed; hosted migration approved.
- [ ] Auth signup disabled; administrator MFA policy and invitations verified.
- [ ] Real locations, catalog, inventory and employees configured.
- [ ] Production domains, DNS, HTTPS and canonical redirects verified.
- [ ] Maintenance jobs active with monitored failures.
- [ ] Clean storefront/admin/POS smoke test passed with payments disabled.
- [ ] Manual payment and reconciliation operating procedure acknowledged.
- [ ] Rollback owner, incident contact and backup owner available.

The release is **NO-GO** until every applicable box is recorded. Once these
deployment-only checks pass, the internal security decision is **GO for the
no-integrated-payments scope**. Klap or TUU activation requires a separate
provider-contract, credential, webhook/terminal and security approval.
