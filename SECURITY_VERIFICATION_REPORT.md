# Hanami Adversarial Security Verification Report

Base: `b2ccfcf` on `release/hanami-staging-preview`. This review treated the previous assessment and remediation as untrusted claims and re-read all four security documents before testing. No hosted migration, production deployment, live payment, or external-provider attack was performed.

## Verification environment and limits

The existing disposable SQL harness was invoked against the required fresh-database workflow. It could not start because the Docker Linux engine was unavailable (`failed to connect to ... dockerDesktopLinuxEngine`). Therefore no result below is labeled as a successful database or concurrency execution unless it came from a local non-database test. The harness was extended with canonical migrations, privilege checks, POS concurrency, final-admin concurrency, and financial snapshot checks so the same evidence can be collected when Docker is available.

Application checks that did run: TypeScript, unit tests, production build, lint, dependency audit, secret scan, and diff checks. Unit tests include idempotency, tracking-token, and log-redaction regressions.

## Finding verification matrix

| ID | Attack scenario | Verification method | Expected result | Observed result / evidence | Remediation commit | Residual risk | Status |
|---|---|---|---|---|---|---|---|
| SEC-001 | Apply local migrations against already-applied hosted versions | Read-only migration history plus local ID inspection | Unique ordered IDs without changing old files | Hosted history showed `00100`/`00200` already applied; prepared files are `00400`/`00500`, with `00600` subsequent | `3989d5c`, `ec66c80`, `8c22397` | Isolated apply still needs Docker/DB | Partially verified |
| SEC-002 | POS/unauthorized roles invoke employee membership mutation | Static route trace plus prepared function grants | Only active admin through server contract can mutate | Routes call service-only membership RPCs; anon/authenticated execute checks are in SQL regression suite but could not run | `ec66c80`, `8c22397` | Hosted-equivalent grants unverified | Partially verified |
| SEC-003 | Assigned POS employee requests another location’s sales or creates a sale there | Route/function trace; negative SQL fixture added | Deny missing assignment; allow admin globally | `requirePosLocation`, location-filtered listing, and `employee_can_access_location`/POS contract enforce deny-by-default | `ec66c80`, `8c22397` | Actual database execution blocked | Partially verified |
| SEC-004 | Two administrators concurrently deactivate/demote the final administrators | Advisory-lock function plus concurrent SQL workers added | At most one safe mutation; one active admin remains | `update_employee_membership` locks and rechecks count; concurrent worker test is prepared, not executed | `ec66c80`, `8c22397` | Database race proof blocked | Partially verified |
| SEC-005 | Guest submits a known customer email/phone with altered profile or consent | Checkout source trace and mutation review | Existing profile and consent remain unchanged | Checkout now always creates a guest customer and never searches/attaches by contact data | `ec66c80`, pending verification commit | Guest duplication/merge workflow remains | Remediated in source; runtime unverified |
| SEC-006 | Concurrent identical POS submissions, changed payload reuse, or lost response | Contract trace, fingerprint unit test, disposable concurrency workers added | One durable sale; changed payload rejected; repeated key recovers result | Actor/location/fingerprint binding and advisory idempotency lock are present; SQL workers could not run | `ec66c80`, `8c22397` | Atomicity and stock state unverified in PostgreSQL | Partially verified |
| SEC-007 | Duplicate accrual, reversal below/at reward threshold, duplicate redemption | Loyalty migration inspection and prepared SQL checks | Reward delta reverses exactly once; redemption key is idempotent | `reward_delta`, `reversed_at`, row locks, and keyed redemption were added; SQL not executed | `ec66c80`, pending verification commit | Campaign must remain disabled until SQL passes | Partially verified |
| SEC-008 | UUID-only tracking request or token for another order | Tracking route inspection and token unit test | UUID alone/foreign token denied; no cache leakage | New orders use random 32-byte token hashes, private no-store responses; UUID-only legacy requests now return 410 | `ec66c80`, pending verification commit | Existing users need new links after deployment | Remediated in source; runtime unverified |
| SEC-009 | Hanami requests Mirador-only location catalog | Brand/location source trace | Request rejected before inventory query | Catalog now calls `isEligiblePickupLocation` before querying inventory | `ec66c80` | Cross-brand integration execution remains | Remediated in source |
| SEC-010 | Omit rate-limit configuration or force limiter failure | Source inspection and unit/build checks | Sensitive flows fail closed | Limiter is enabled unless explicitly set to `false`; RPC failures return 503 | `ec66c80` | Deployment must prohibit unsafe explicit disable | Remediated in source; deployment unverified |
| SEC-011 | Clickjacking, MIME sniffing, CSP and referrer attacks | `next.config.ts` and build inspection | Security headers present on responses | CSP, frame, MIME, referrer and permissions headers configured; deployed headers not observable here | `ec66c80` | CSP still permits `unsafe-inline`; HSTS/edge headers unverified | Partially verified |
| SEC-012 | Inject `=`, `+`, `-`, or `@` into admin CSV data | Shared export helper and unit/source inspection | Spreadsheet treats value as text | `escapeCsvCell` prefixes formula-leading values; both exports use `toCsv` | `ec66c80` | Spreadsheet-client interoperability not executed | Remediated in source |
| SEC-013 | Force database/RPC errors and inspect HTTP response | Error-path source scan | Stable public errors, no internal messages | Identified sensitive handlers no longer return `error.message`; grep found no remaining API response use | `ec66c80` | Full provider fault injection unavailable | Remediated in source |
| SEC-014 | Fail between Auth invitation and membership/audit creation | Route/function trace and cleanup review | No active membership; Auth cleanup failure is explicit | Membership/audit are transactional; Auth delete now retries three times and reports failure | pending verification commit | Auth provider failure can leave an unprivileged invited user for review | Partially remediated |
| SEC-015 | Search with PostgREST operators/metacharacters | Source inspection and bounded query rewrite | Search cannot broaden the filter expression | Separate escaped/bounded `ilike` queries replace raw `.or` interpolation | `ec66c80` | PostgREST fuzz execution blocked with Docker | Remediated in source |
| SEC-016 | Cross-site admin mutation or weak session cookie | Proxy/cookie source review and unit/build checks | Cross-origin mutation denied; cookies explicit | Admin API mutations require same Origin; cookies request Secure/HttpOnly/SameSite=Lax/path | `ec66c80` | Deployed Set-Cookie, logout, expiry and revocation unverified | Partially verified |
| SEC-017 | Forged/replayed Klap confirmation or altered amount | Existing webhook source and unit signature tests | Forgery/replay/amount mismatch denied | Signature, provider reference, event fingerprint, amount and state checks remain; no provider contract was invented | — | Official Klap contract/test vectors unavailable; payment activation remains blocked | Externally blocked |
| SEC-018 | Spam public privacy/wholesale endpoints with missing limiter env | Source inspection | Requests throttle or fail closed | Default limiter now enabled; limiter failure returns 503 | `ec66c80` | Duplicate suppression, email quotas and deployed RPC unverified | Partially verified |
| SEC-019 | Reach vulnerable transitive dependency paths | `npm audit --audit-level=moderate` | No unresolved advisories | Audit reports zero vulnerabilities after lockfile-only fix | `ec66c80` | CI/install-script policy still needs review | Verified locally |
| SEC-020 | Known contact value causes guest order/loyalty attachment to victim | Newly discovered during adversarial review; checkout trace | Anonymous checkout cannot attach to canonical customer | Guest checkout now always inserts a new guest customer | pending verification commit | Intentional duplicate guest records require later authenticated merge design | Remediated in source; runtime unverified |
| SEC-021 | Auth deletion fails after membership RPC failure | Newly discovered during resilience review; mocked/source path | Failure is retried and never reported as clean | Three bounded delete attempts and explicit review error were added; no membership is created if RPC fails | pending verification commit | External Auth cleanup still needs mock/integration execution | Partially remediated |

## Authorization scenario results

The source-level route matrix shows: anonymous requests reach `requireAdmin`/`requirePos` and are denied; POS requests to admin-only handlers are denied; inactive memberships fail active-row authorization; POS locations require explicit assignment; admin users are global by design; employee mutation functions are service-role-only and re-check active admin membership; and tracking is brand-bound and token-bound for new orders. These are **partially verified**, not database-proven, because the disposable database could not start.

## Financial and concurrency results

The prepared database suite now covers identical POS requests, changed idempotency payloads, durable attempt/order count, final-admin races, RLS/ACL/function grants, loyalty function behavior, and the existing reservation/payment lifecycle suites. No database state was changed in this run because Docker was unavailable. No hosted or production financial records were touched.

## Web and secret review

- `git grep` found no actual credentials; only documented placeholders and server-only variable names.
- No application API response still returns raw `error.message`.
- Admin redirects accept only same-site absolute paths; no external redirect was found.
- Brand origin resolution uses an allowlist of `Host` values; forwarded-host trust is not used by application brand resolution.
- Authenticated admin mutation requests require a matching `Origin` header in Proxy.
- Public APIs do not rely on authenticated cookies for checkout, but remain rate-limit dependent.
- CSP/security headers are configured in application code, but deployed response headers remain unverified.

## Final recommendation

**NO-GO for production.** The implementation is materially stronger, but independent verification is incomplete because the disposable PostgreSQL engine was unavailable. Internal blockers are the unexecuted migration/ACL/RLS/concurrency suite, unverified Auth compensation, legacy tracking-link deployment coordination, and deployed header/cookie/rate-limit checks. The external blocker is the missing official Klap signature contract and test vectors; live Klap/TUU activation must remain disabled.
