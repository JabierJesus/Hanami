# Hanami Security Remediation Report

Base commit: `3989d5c`  
Remediation branch: `release/hanami-staging-preview`  
Scope: application and local migration remediation only. No hosted migration, production deployment, live payment activation, or provider-contract invention was performed.

## Verification summary

- TypeScript: passed.
- Production build: passed.
- Unit tests, including transaction fingerprint and tracking-token tests: passed.
- Lint: passed with existing warning-only findings; no lint errors.
- Disposable SQL/security regression suite: **blocked/unverified** because the local Docker engine was unavailable. The harness was updated to include the new migrations and contract tests, but it was not falsely reported as passed.
- Hosted database: unchanged; no migration was applied.

## Finding status

| ID | Status | Remediation commit | Summary | Residual risk |
|---|---|---|---|---|
| SEC-001 | Remediated locally | This remediation series | New migration `20270101000600` follows the unique `00400`/`00500` versions; prior migrations remain unchanged. | Hosted apply rehearsal and CI history gate still required. |
| SEC-002 | Partially remediated | This remediation series | Employee membership reads/mutations now use narrow SECURITY DEFINER contracts instead of direct `admin_users` writes. | SQL grants/function behavior require disposable/hosted-equivalent verification. Auth invite compensation remains a separate external Auth operation. |
| SEC-003 | Remediated in application and contract | This remediation series | POS history, location listing, and transaction creation require active assignment; admins retain global access. The database transaction contract repeats the check. | Inventory endpoints outside POS still require a full route matrix test. |
| SEC-004 | Remediated in contract | This remediation series | Final-admin checks run under an advisory transaction lock and row lock in `update_employee_membership`. | Requires concurrent SQL execution proof. |
| SEC-005 | Remediated | This remediation series | Guest checkout associates an existing customer but no longer overwrites canonical profile or consent fields. | Existing customer matching by contact value remains a business-identity decision and should be reviewed before introducing self-service profile edits. |
| SEC-006 | Remediated in local contract | This remediation series | `create_pos_transaction` binds actor, location, idempotency key, and fingerprint; locks existing attempts and executes the sale within one database contract. | Requires disposable SQL and failure-injection verification; migration is not hosted. |
| SEC-007 | Not yet remediated | — | Loyalty reversal still needs an immutable reward-delta redesign. | Do not enable a live loyalty campaign. |
| SEC-008 | Partially remediated | This remediation series | New orders receive a random tracking token whose SHA-256 hash is stored; tracking requires the token and uses private no-store responses. | Legacy orders without a token retain a temporary UUID compatibility path and are marked deprecated. |
| SEC-009 | Remediated | This remediation series | Product catalog now rejects brand/location pairs not configured for pickup. | Requires cross-brand/location integration verification. |
| SEC-010 | Remediated in default behavior | This remediation series | Limiting is enabled unless explicitly disabled, and limiter failures remain fail-closed. | Deployment must remove any unsafe explicit disable setting and verify the RPC backend. |
| SEC-011 | Remediated at application layer | This remediation series | Added CSP, clickjacking, MIME, referrer, and permissions headers in `next.config.ts`. | Deployed edge headers/HSTS still require preview verification. CSP may need tightening after asset inventory. |
| SEC-012 | Remediated | This remediation series | CSV exports use shared formula-neutralizing escaping. | Spreadsheet workflow testing remains recommended. |
| SEC-013 | Remediated for identified sensitive routes | This remediation series | Public responses now use stable messages while logs retain only bounded error metadata. | Remaining route handlers should be included in the next grep-based regression check. |
| SEC-014 | Partially remediated | This remediation series | Employee membership/audit writes are atomic inside a database function; invite cleanup remains compensating. | Auth invitation and deletion failure needs integration testing and operational alerting. |
| SEC-015 | Remediated | This remediation series | Customer search uses separate parameterized `ilike` queries with bounded/escaped patterns instead of raw `.or` filter text. | PostgREST behavior should still be fuzz-tested in the disposable database. |
| SEC-016 | Partially remediated | This remediation series | Cookies now explicitly request Secure-by-origin, HttpOnly, SameSite=Lax, and path `/`; authenticated responses use private/no-store where changed. | Set-Cookie, revocation, CSRF/origin, and deployed edge behavior remain unverified. |
| SEC-017 | Externally blocked / unverified | — | Replay, provider reference, amount, and state checks remain; no signature algorithm was changed without provider documentation. | Production payment activation remains blocked until Klap supplies/validates the exact contract and test vectors. |
| SEC-018 | Partially remediated | This remediation series | Default rate limiting now fails closed for privacy/wholesale flows as well. | Duplicate suppression, email quotas, and deployed limiter behavior remain to be verified. |
| SEC-019 | Remediated locally | This remediation series | `npm audit fix --package-lock-only` updated the lockfile; `npm audit --audit-level=moderate` now reports zero vulnerabilities. | CI must repeat the audit and review install-script policy before release. |

## Files changed

- `supabase/migrations/20270101000600_security_remediation_contracts.sql`
- `supabase/tests/security_remediation_contracts.sql`
- `scripts/run-disposable-sql-tests.ps1`
- POS, employee, customer, tracking, product, location, CSV, rate-limit, cookie, header, and error-handling files listed by the remediation commits.

## Release decision

**NO-GO remains in force.** The remaining blockers are the unverified SQL contract suite, loyalty reversal correctness, payment-provider signature contract, dependency advisories, legacy tracking compatibility, and deployed security configuration. No production or hosted migration should occur until those gates are independently verified.
