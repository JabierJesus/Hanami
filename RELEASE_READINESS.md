# Hanami — First Operational Release Readiness

Base commit: `183d6d9` plus the release-preparation changes in this branch.

This procedure prepares one production release with integrated payments disabled. It does not deploy, apply hosted migrations, or activate Klap/TUU.

The ordered operator procedure is maintained in
`FINAL_DEPLOYMENT_RUNBOOK.md`; this document remains the release gate and
evidence summary.

## Release scope

Included: Hanami and Mirador storefronts, administration, employee management, inventory, CRM, loyalty configuration, sales reporting, POS cash/transfer/manual-card confirmation, and wholesale inquiries when Resend is configured.

Intentionally disabled: online Klap checkout, Klap production webhooks, TUU terminal calls, and any provider-backed payment approval. Manual card confirmation remains an operational POS workflow and must not be described as provider verification.

## Completed controls and evidence

- Disposable full migration, RLS, privilege, POS atomicity/idempotency, inventory concurrency, final-admin concurrency, loyalty, CRM and financial-preservation verification passed through `20270101000900`.
- `SECURITY_VERIFICATION_REPORT.md` records the evidence and residual deployment checks.
- Guest checkout does not attach to canonical customers by known contact data.
- New order tracking requires a secure token; legacy UUID-only tracking returns `410`.
- Admin mutations require authorization and same-origin checks; rate limiting fails closed.
- Production runtime now supports `HANAMI_ENV=production` only with `KLAP_ENV=disabled` and online checkout false.
- Cookies, security headers, CSV escaping, error redaction, transaction idempotency, and employee compensation controls are implemented and locally tested.

## Launch blockers

CRM campaign, brand-consent, segmentation, coupon, loyalty-access, receipt
outbox, unsubscribe/suppression and automation contracts are implemented.
Local synthetic E2E verification covers campaign lifecycle, America/Santiago
events, concurrent redemption, retry claiming, duplicate prevention and
financial-record preservation.

Do not authorize release until the operator has completed and recorded:

1. Supabase production project selection, PITR/backup confirmation, and restore rehearsal in an isolated project.
2. Operator review and approval of every value in `BUSINESS_CONFIGURATION.md` that is required for public operation.
3. Exact production environment configuration with staging credentials excluded.
4. Production administrator provisioning and location/employee assignments.
5. Production domain/DNS/HTTPS verification for both brands.
6. Deployed checks for cookies, security headers, CSRF Origin behavior, rate limiting, no-store tracking responses, and disabled payment endpoints.
7. pg_cron installation and monitoring for the three required maintenance jobs.
8. A clean storefront/admin/POS smoke test using a real approved employee account, without live payments.
9. If CRM email is enabled for launch, Resend domains, sender identities,
   webhook secret, cron secret, scheduler, suppression monitoring and a
   controlled internal pilot must be approved. CRM remains fully usable with
   sending disabled.

External provider activation is not a launch requirement for this release. Klap/TUU remain disabled.

## Migration sequence

Apply only after backup and isolated restore rehearsal, using the exact files below in order. Do not rename or edit previously applied files, and do not use a hosted `db push` without an approved change window.

1. `supabase/migrations/00000000000000_remote_public_baseline.sql`
2. `20261215000100_customer_contact_policy.sql`
3. `20261216000010_verify_baseline_rbac.sql`
4. `20261216000100_phase1_payment_infrastructure.sql`
5. `20261216000200_allow_approved_expired_reservation_fulfillment.sql`
6. `20261216000300_phase2b_operational_resilience.sql`
7. `20261216000400_harden_legacy_database_privileges.sql`
8. `20270101000100_phase3d_multibrand.sql`
9. `20270101000200_payment_late_approval_status_correction.sql`
10. `20270101000300_tuu_terminal_foundation.sql` — foundation only; does not activate TUU.
11. `20270101000400_pos_transaction_attempts.sql`
12. `20270101000500_internal_operations.sql`
13. `20270101000600_security_remediation_contracts.sql`
14. `20270101000700_crm_marketing_automation.sql`
15. `20270101000800_loyalty_customer_access.sql`
16. `20270101000900_crm_pgcrypto_search_path.sql`

The disposable runner is the reference ordering and regression sequence. Hosted application of this chain remains an operator-controlled action and was not performed by this work.

## Backup and recovery

Before any hosted migration, the operator must:

1. Confirm Supabase PITR and retention settings in the project dashboard.
2. Export a named, encrypted custom-format backup using an operator-only `DATABASE_URL`:

   ```powershell
   $env:PGPASSWORD = '<process-local secret input>'
   pg_dump --format=custom --no-owner --no-acl --file=hanami-pre-release-YYYYMMDD.dump $env:DATABASE_URL
   Remove-Item Env:PGPASSWORD
   ```

   Never commit the dump or print the connection string/password.
3. Restore the dump into a separate disposable project first:

   ```powershell
   pg_restore --clean --if-exists --no-owner --dbname=$env:RESTORE_DATABASE_URL hanami-pre-release-YYYYMMDD.dump
   ```

4. Compare counts/hashes for customers, orders, order items, payments, payment events, reservations, and inventory movements; run the disposable SQL regression suite against the restored copy.
5. If a migration fails, stop. Preserve the database, capture the migration/error, and restore the isolated copy or use the provider’s PITR recovery process. Do not edit or delete migration history and do not “repair” production with ad-hoc SQL.

## Required production configuration

Server/public runtime values:

- `HANAMI_ENV=production`
- `VERCEL_ENV=production`
- `KLAP_ENV=disabled`
- `NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT=false`
- `NEXT_PUBLIC_SUPABASE_URL` for the approved production project
- `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` for that project
- `SUPABASE_SECRET_KEY` server-only
- `HANAMI_RATE_LIMITING_ENABLED=true`

Optional wholesale values, only when configured: `RESEND_API_KEY`, `WHOLESALE_EMAIL_FROM`, and `WHOLESALE_EMAIL_TO`.

CRM values, all server-only except the public base URLs:

- HANAMI_MARKETING_SENDING_ENABLED=false
- HANAMI_TRANSACTIONAL_EMAIL_ENABLED=false
- HANAMI_EMAIL_PROVIDER=mock
- RESEND_API_KEY, RESEND_WEBHOOK_SECRET, HANAMI_MARKETING_CRON_SECRET
- HANAMI_MARKETING_FROM, MIRADOR_MARKETING_FROM
- HANAMI_EMAIL_FROM, MIRADOR_EMAIL_FROM
- HANAMI_PUBLIC_BASE_URL, MIRADOR_PUBLIC_BASE_URL

Register /api/webhooks/resend and schedule authenticated
/api/marketing/cron in America/Santiago only after the operator approves real
delivery. Local and first-release defaults remain fail-closed.

Must be absent in this release: `KLAP_API_KEY`, `KLAP_API_BASE_URL`, `KLAP_WEBHOOK_BASE_URL`, `KLAP_RETURN_BASE_URL`, `VERCEL_AUTOMATION_BYPASS_SECRET`, and TUU credentials. Never place a secret in a `NEXT_PUBLIC_*` variable.

Vercel and Supabase environments must be populated separately. Verify the Supabase hostname and `HANAMI_ENV` together before saving; staging must remain `qxrqxkoxmyqptdzieyle` and must never be copied into production.

## Employee and location setup

1. Create/verify production locations, addresses, hours, contact information, pickup availability, and inventory thresholds.
2. Create the first administrator through the secure Auth/invitation flow.
3. Create additional administrators and POS employees with explicit location assignments.
4. Sign in with a clean browser session and verify admin/POS access boundaries.
5. Load the approved catalog, product visibility, prices, promotions, and starting inventory.
6. Confirm the first operational day’s cash, transfer, and manual-card procedures with staff.

## Scheduled jobs and monitoring

After migrations and only after confirming `pg_cron` is enabled, an operator runs `supabase/hosted/expire_order_reservations.sql` in the approved production SQL editor. Verify these jobs are active:

- `hanami-expire-reservations` every minute.
- `hanami-clean-rate-limits` at minute 15 of every hour.
- `hanami-reconcile-maintenance` every five minutes.

Monitor job failures, reconciliation-required payments, invalid webhooks, negative/insufficient inventory, Auth invitation cleanup failures, wholesale delivery failures, and application 5xx responses. Keep financial and audit records immutable.

Add hanami-marketing-cron as an authenticated POST to /api/marketing/cron in
America/Santiago, and monitor Resend webhook delivery at
/api/webhooks/resend for signature failures, replay duplicates and
bounce/complaint suppression.

## Final authorization checklist

- [ ] `BUSINESS_CONFIGURATION.md` approved and all required values supplied.
- [ ] Production Supabase project and domains independently confirmed.
- [ ] PITR/backup completed and isolated restore rehearsed.
- [ ] Migration hashes/order reviewed; hosted migration approval recorded.
- [ ] Production environment has `KLAP_ENV=disabled` and checkout false.
- [ ] No staging credentials, bypass secret, Klap credentials, or TUU credentials are present.
- [ ] Employee/location/catalog/inventory setup approved.
- [ ] Cookies, headers, CSRF, rate-limit, tracking, and disabled payment smoke checks passed on the deployed target.
- [ ] Maintenance jobs active and monitored.
- [ ] CRM migration 00700, 00800 and 00900 order/hashes reviewed; CRM sending
      is disabled unless Resend configuration and pilot approval are recorded.
- [ ] Manual payment/reconciliation operating procedure acknowledged.
- [ ] Rollback owner and incident contact available.

Release authorization remains **NO-GO** until every applicable checklist item is recorded by the operator. After those deployment-only checks pass, the internal security decision is **GO for this no-integrated-payments scope**. Klap/TUU activation requires a separate provider-contract and security approval.
