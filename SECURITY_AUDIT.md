# Hanami Security Audit — Phase 1

## Scope and method

This is a source-led pre-production assessment against OWASP ASVS Level 2, the OWASP API Security Top 10, relevant CWE classifications, and CVSS 4.0-style impact/exploitability prioritization. I traced sensitive browser flows through route handlers, authorization helpers, Supabase calls/RPCs, migration privilege changes, and payment webhook code. I used safe local searches, dependency audit, TypeScript/lint/test checks, and a read-only hosted migration listing. I did not attack external providers, apply migrations, change hosted data, enable payments, or remediate application findings.

Status labels: **Confirmed** means directly evidenced in source or read-only metadata; **Suspected** means a credible issue requiring a focused proof or contract review; **Configuration-dependent** means deployment/runtime settings determine exposure; **Unverified control** means source or tests do not establish the control in the deployed environment.

## Executive decision

**NO-GO for production.** The highest-priority blockers are missing enforcement of location assignment for POS operations, a privilege mismatch that makes employee management incompatible with the hardened database grants, non-atomic POS transaction recovery, unauthenticated customer-profile mutation during checkout, and a concurrency race protecting the final administrator. Payment webhook contract verification, deployed rate-limit state, cookie/header configuration, and hosted RLS/function grants also remain unverified. The status can change only after the remediation plan is implemented, migrated in a controlled non-production environment, and verified with authorization, concurrency, payment-state, privacy, and recovery tests.

## Findings

### SEC-001 — Prepared migration versions collide with hosted history

- **Status / severity:** Confirmed; High release-integrity blocker (CVSS 4.0: high integrity/availability risk to schema deployment).
- **CWE / OWASP:** CWE-1357 (reliance on undefined/incorrect database schema state); ASVS V1.10, V14.2.
- **Affected files:** Previously prepared `supabase/migrations/20270101000100_pos_transaction_attempts.sql` and `20270101000200_internal_operations.sql`; existing applied files `20270101000100_phase3d_multibrand.sql` and `20270101000200_payment_late_approval_status_correction.sql`.
- **Evidence:** Read-only `supabase migration list --project-ref qxrqxkoxmyqptdzieyle` reported remote `20270101000100`, `20270101000200`, and `20270101000300` state, while the local prepared files reused the first two versions. The prepared files were moved locally to `20270101000400` and `20270101000500`; no existing migration was renamed or modified and no hosted migration was applied.
- **Attacker privileges / prerequisites:** None for the collision itself; a deployment or operator must run migrations in the conflicted tree.
- **Impact:** Wrong migration ordering, skipped schema changes, or an operator applying an unintended SQL file can break transaction recovery or privilege boundaries.
- **Recommended remediation:** Keep the unique local versions, add CI uniqueness/order checks, and require a migration-history diff before any apply.
- **Verification:** Compare local IDs with remote history and run the migration parser in CI; apply only in an isolated non-production database first.
- **Confidence:** High.

### SEC-002 — Employee management uses a table access path removed by hardening

- **Status / severity:** Confirmed; High release blocker.
- **CWE / OWASP:** CWE-862, CWE-863; API5 Broken Function Level Authorization; ASVS V4.
- **Affected files:** `app/api/admin/employees/route.ts:19-63`; `lib/supabase-server.ts:1-9`; `supabase/migrations/20261216000400_harden_legacy_database_privileges.sql:5-34`.
- **Evidence:** Employee routes use the server secret client for direct `admin_users` select/upsert/update/delete. The hardening migration revokes broad table privileges and grants only `select` on `admin_users` to `authenticated`; it does not grant the service role the mutation contract these handlers require. Prior staging behavior recorded a 403 permission error for direct `admin_users` access with the service key.
- **Attacker privileges / prerequisites:** An authenticated administrator is required to invoke the route; this is primarily a broken privileged operation, not evidence that an anonymous attacker can mutate employees.
- **Impact:** Employee creation and management fail or become dependent on accidental grants, encouraging unsafe emergency privilege changes.
- **Recommended remediation:** Replace direct privileged table mutations with narrowly scoped, authenticated server/database functions that enforce actor role, active status, final-admin protection, and audit writes atomically. Do not broaden table grants.
- **Verification:** Execute allow/deny matrix tests against actual hosted-equivalent grants, including POS, inactive admin, cross-location, and final-admin cases.
- **Confidence:** High.

### SEC-003 — POS location assignment is not enforced server-side

- **Status / severity:** Confirmed; High.
- **CWE / OWASP:** CWE-639; API1 Broken Object Level Authorization and API5 Broken Function Level Authorization; ASVS V4.2.
- **Affected files:** `lib/admin-role.ts:24-43`; `app/api/admin/pos/route.ts:9-12,40-137`; `app/api/admin/locations/route.ts`.
- **Evidence:** `requirePos()` checks only `admin`/`pos` role. POS history and order creation accept a caller-supplied `locationId`; no query verifies membership in `employee_locations`. The prepared migration creates that assignment table but does not integrate it into the route authorization.
- **Attacker privileges / prerequisites:** Any active POS employee who knows or guesses another location UUID.
- **Impact:** Cross-location sales, history disclosure, inventory/terminal misuse, and incorrect financial attribution.
- **Recommended remediation:** Derive allowed locations from a server-side authorization contract and reject any requested location outside that set. Admins may be explicitly global; POS users should be location-scoped. Enforce the same rule in the underlying mutation function.
- **Verification:** Test every POS read/write with assigned, unassigned, inactive, cross-brand, and concurrent role/location changes.
- **Confidence:** High.

### SEC-004 — Final-administrator protection has a time-of-check/time-of-use race

- **Status / severity:** Confirmed; High.
- **CWE / OWASP:** CWE-362; API5; ASVS V4.2/V4.3.
- **Affected file:** `app/api/admin/employees/route.ts:54-60`.
- **Evidence:** The handler counts active admins in a separate query and then performs a separate update. Two simultaneous requests can both observe more than one administrator and deactivate/demote both.
- **Attacker privileges / prerequisites:** Two authenticated administrator requests, or a race induced by an administrator-facing automation/client.
- **Impact:** Administrative lockout and loss of authorized employee control.
- **Recommended remediation:** Put final-admin checks and the mutation under one database transaction with row/advisory locking and a constraint/function contract; audit the actor and subject atomically.
- **Verification:** Concurrently issue demotion/deactivation requests against a two-admin fixture and prove exactly one safe result.
- **Confidence:** High.

### SEC-005 — Anonymous checkout can overwrite an existing customer profile

- **Status / severity:** Confirmed; High privacy/integrity risk.
- **CWE / OWASP:** CWE-639, CWE-285; API1/API6; ASVS V4 and V6.
- **Affected file:** `app/api/orders/route.ts:286-320` and customer update path before the order RPC.
- **Evidence:** An unauthenticated checkout looks up a customer by submitted email/phone and updates name, birthday, email, marketing consent, and consent timestamp from the request. Possession of a known email or phone number is sufficient; no customer-authentication proof is required.
- **Attacker privileges / prerequisites:** Anonymous access plus a known customer contact value.
- **Impact:** Personal-data corruption, unwanted marketing consent changes, birthday/profile tampering, and possible customer matching errors.
- **Recommended remediation:** Separate guest-order identity from authenticated profile mutation. Require verified customer ownership for profile changes; only append order contact data to a guest order or use a tightly limited merge rule.
- **Verification:** Submit checkout payloads for an existing customer and assert immutable profile fields and consent remain unchanged without verified authentication.
- **Confidence:** High.

### SEC-006 — POS order creation and transaction-attempt ledger are not atomic

- **Status / severity:** Confirmed; High financial integrity risk.
- **CWE / OWASP:** CWE-662, CWE-667; API6 Unrestricted Access to Sensitive Business Flows; ASVS V6/V11.
- **Affected file:** `app/api/admin/pos/route.ts:74-137`; `supabase/migrations/20270101000400_pos_transaction_attempts.sql:2-20`.
- **Evidence:** The route inserts/updates `pos_transaction_attempts`, calls `create_pos_order` separately, and ignores errors when marking the attempt failed or completed. An order RPC can succeed while the completion update fails, leaving a pending attempt; the inverse can also produce misleading recovery state.
- **Attacker privileges / prerequisites:** Authenticated POS/admin user; transient database failure or process interruption is sufficient.
- **Impact:** Duplicate operator work, unreconciled sales, incorrect pending/completed state, and financial reconciliation burden. The code does not automatically create a second sale for an ambiguous key, which is good, but does not prove the original transaction outcome.
- **Recommended remediation:** Make the idempotency record and sale transition one database contract, with explicit reconciliation state and durable error handling. Never retry an ambiguous financial operation as a new sale.
- **Verification:** Inject failures between each database operation, refresh/reconnect, repeat the same idempotency key, and reconcile against exactly one order.
- **Confidence:** High.

### SEC-007 — Prepared loyalty reversal can decrement rewards without proving an earned reward

- **Status / severity:** Confirmed in the local, not-hosted migration; Medium/High business-logic risk.
- **CWE / OWASP:** CWE-841; API6; ASVS V6.
- **Affected file:** `supabase/migrations/20270101000500_internal_operations.sql:42-66`.
- **Evidence:** `reverse_loyalty_for_order` decrements `rewards_available` while reversing an order accrual. The function must prove that the reversed accrual actually crossed a reward threshold and must be idempotent for repeated cancellation/refund events. The current schema/function logic does not establish that invariant from the event row.
- **Attacker privileges / prerequisites:** An authorized order-status mutation, or duplicate cancellation/refund event.
- **Impact:** Loss or creation of customer rewards and inconsistent loyalty balances.
- **Recommended remediation:** Store an immutable accrual event with its reward delta, reverse only that event once, and lock/check the order’s completed state and prior reversal. Do not enable a campaign by default.
- **Verification:** Test below-threshold, threshold-crossing, duplicate cancellation, refund, and re-completion sequences.
- **Confidence:** High for local SQL; hosted exposure is unverified because the migration is not applied.

### SEC-008 — Order tracking uses a bearer UUID without a separate tracking secret

- **Status / severity:** Confirmed; Medium.
- **CWE / OWASP:** CWE-639; API1; ASVS V4.2/V9.
- **Affected file:** `app/api/orders/[orderId]/route.ts`.
- **Evidence:** Tracking authorization is possession of the order UUID, subject to a 48-hour age window and limited fields. There is no separate high-entropy tracking token or customer authentication.
- **Attacker privileges / prerequisites:** Guessing, obtaining, referrer leakage, log leakage, or accidental disclosure of an order UUID within 48 hours.
- **Impact:** Exposure of order status, total, pickup location, and limited customer/order metadata.
- **Recommended remediation:** Issue a separate tracking token, store only a hash, compare it server-side, avoid putting it in third-party-referrer-bearing URLs, and consider minimizing returned fields.
- **Verification:** Confirm UUID alone fails and token possession is required; test caching, referrer, and logging behavior.
- **Confidence:** High.

### SEC-009 — Product catalog does not enforce brand pickup-location eligibility

- **Status / severity:** Confirmed; Medium.
- **CWE / OWASP:** CWE-639; API1/API3.
- **Affected file:** `app/api/products/route.ts:33-111`.
- **Evidence:** The handler validates that a location is active and filters inventory/brand visibility, but unlike checkout and promotion routes it does not call `isEligiblePickupLocation` for the resolved brand. A caller can request a valid location outside the current brand’s configured pickup set.
- **Impact:** Cross-brand catalog/inventory disclosure and a UI/server mismatch that can lead to invalid pickup selections.
- **Recommended remediation:** Apply the same brand-location authorization predicate before catalog queries and enforce it in the order contract.
- **Verification:** Request every brand/location combination and assert only configured pairs return catalog data.
- **Confidence:** High.

### SEC-010 — Rate limiting is disabled unless an environment flag is enabled

- **Status / severity:** Configuration-dependent; High if absent in deployment.
- **CWE / OWASP:** CWE-770; API4 Unrestricted Resource Consumption; ASVS V7.
- **Affected file:** `lib/rate-limit.ts:37-73`.
- **Evidence:** `enabled()` returns true only for `HANAMI_RATE_LIMITING_ENABLED === "true"`; otherwise `consumeRateLimit` returns null. This affects login, checkout, tracking, promotion, privacy, wholesale, and webhook-invalid scopes.
- **Impact:** Credential stuffing, order/promotion abuse, privacy-request spam, webhook probing, and resource exhaustion.
- **Recommended remediation:** Fail closed for sensitive public/auth flows, make the production/staging setting explicit and startup-validated, and monitor limiter backend failures.
- **Verification:** Inspect deployed environment configuration and send bounded rate-limit tests for each scope; confirm 429 responses and durable counters.
- **Confidence:** High for source; deployed exposure configuration-dependent.

### SEC-011 — Security headers and CSP are not defined in the application configuration

- **Status / severity:** Confirmed at application layer; Medium, deployment-dependent.
- **CWE / OWASP:** CWE-1021; ASVS V14.
- **Affected file:** `next.config.ts` (no headers/CSP configuration).
- **Evidence:** No application-level CSP, frame-ancestors/X-Frame-Options, Referrer-Policy, Permissions-Policy, or explicit HSTS configuration was found. A platform edge could add some of these, but that was not verified.
- **Impact:** Larger XSS/clickjacking/referrer exposure if a deployment layer does not supply equivalent controls.
- **Recommended remediation:** Define a tested header policy at the application or verified edge layer, including a nonce-compatible CSP where practical.
- **Verification:** Inspect deployed response headers on public, admin, API, and error responses.
- **Confidence:** High for source; deployment control unverified.

### SEC-012 — Administrative CSV exports are vulnerable to formula injection

- **Status / severity:** Confirmed; Medium/Low (CVSS depends on spreadsheet workflow).
- **CWE / OWASP:** CWE-1236; ASVS V5.3.
- **Affected files:** `app/admin/page.tsx` export function; `app/admin/inventory/page.tsx` export function.
- **Evidence:** User/product/reason/movement values are quoted but not neutralized when beginning with `=`, `+`, `-`, or `@`.
- **Attacker privileges / prerequisites:** A customer, product, or inventory value must reach an administrator’s export, and the administrator must open it in a formula-capable spreadsheet.
- **Impact:** Formula execution, data exfiltration through spreadsheet features, or misleading exported reports.
- **Recommended remediation:** Prefix dangerous cells with a single quote or tab after defining an export policy; preserve numeric columns as numeric only after strict validation.
- **Verification:** Export attacker-controlled values and inspect the resulting file in LibreOffice/Excel-safe mode.
- **Confidence:** High.

### SEC-013 — Raw database error messages are returned from sensitive routes

- **Status / severity:** Confirmed; Low/Medium.
- **CWE / OWASP:** CWE-209; ASVS V7.4.
- **Affected files:** `app/api/orders/route.ts:525`; `app/api/admin/pos/route.ts:130`; related admin route error paths.
- **Evidence:** Several JSON error responses include `error.message` from Supabase/RPC/provider failures. These messages can expose relation names, policy failures, provider state, or implementation detail.
- **Impact:** Reconnaissance and information leakage; potentially sensitive payment/provider details.
- **Recommended remediation:** Return stable public error codes/messages, log correlation IDs server-side, and redact provider/database details.
- **Verification:** Force representative database, RPC, and provider errors and assert response bodies contain no internal messages.
- **Confidence:** High.

### SEC-014 — Employee creation/update has non-atomic side effects and ignored audit errors

- **Status / severity:** Confirmed; Medium.
- **CWE / OWASP:** CWE-755, CWE-664; ASVS V4.3/V10.
- **Affected file:** `app/api/admin/employees/route.ts:33-63`.
- **Evidence:** Auth invitation, membership upsert, location inserts, and audit insert are separate operations. Location/audit insert errors are ignored on creation, and audit failure is ignored on update. Cleanup of the invited Auth user is also a separate compensating action.
- **Impact:** Employees without intended assignments, missing audit evidence, or partially provisioned privileged accounts.
- **Recommended remediation:** Use a narrow transaction/function or durable saga with explicit rollback/compensation and fail-closed audit handling.
- **Verification:** Inject failure after each step and assert no unauthorized active membership remains and every successful mutation has an audit record.
- **Confidence:** High.

### SEC-015 — Customer search passes unescaped input into a PostgREST filter expression

- **Status / severity:** Suspected; Medium.
- **CWE / OWASP:** CWE-943; API8 Security Misconfiguration / injection-related API risk; ASVS V5.
- **Affected file:** `app/api/admin/customers/route.ts:19-44`.
- **Evidence:** `search` is inserted into `.or(\`name.ilike.%${search}%,phone.ilike.%${search}%\`)` without a server-side length/character/escape policy. This is not direct SQL concatenation, but PostgREST filter syntax can be altered by metacharacters.
- **Impact:** Query broadening, errors, or unintended customer-result disclosure to an authorized admin.
- **Recommended remediation:** Escape PostgREST pattern/filter metacharacters, impose a server-side length limit, or use separate parameterized predicates.
- **Verification:** Fuzz commas, parentheses, wildcard, backslash, and operator tokens and assert query scope remains exactly the intended two fields.
- **Confidence:** Medium; requires a focused PostgREST behavior test.

### SEC-016 — Cookie security and deployed session behavior are not established by source alone

- **Status / severity:** Unverified control; Medium if defaults/deployment are unsafe.
- **CWE / OWASP:** CWE-614/CWE-1275; ASVS V3.
- **Affected files:** `lib/supabase/cookie-options.ts:1-5`; `proxy.ts`; Supabase SSR client setup.
- **Evidence:** The project cookie helper specifies only `secure` based on URL. HttpOnly, SameSite, path, expiry, revocation-on-deactivation, and deployment cookie behavior rely on library/default/edge behavior. Browser tests cannot prove all production properties.
- **Impact:** Session theft, CSRF exposure, or sessions remaining usable after deactivation.
- **Recommended remediation:** Pin and document cookie attributes, verify logout/revocation and deactivation behavior in a deployed environment, and add explicit CSRF/origin defenses for state-changing browser routes where required.
- **Verification:** Inspect `Set-Cookie` responses, test cross-site requests, session expiry, logout, password reset/invite, and deactivation.
- **Confidence:** Medium.

### SEC-017 — Klap webhook signature construction is contract-dependent and not HMAC

- **Status / severity:** Suspected/configuration-dependent; High until provider contract is independently confirmed.
- **CWE / OWASP:** CWE-347; ASVS V6.4.
- **Affected files:** `lib/klap-signature.ts`; `app/api/webhooks/klap/route.ts`.
- **Evidence:** Verification uses SHA-256 over concatenated reference/provider ID/API key and timing-safe comparison. Replay/event fingerprint handling and amount checks are present, but the report cannot independently establish that this exact construction is Klap’s required authenticated-message scheme or that key rotation is safe.
- **Impact:** If the provider contract differs or key material is exposed, forged payment state transitions could approve/reject orders.
- **Recommended remediation:** Validate against official provider documentation/test vectors; prefer a keyed HMAC or provider-specified signature with canonical payload, timestamp, nonce, and rotation. Keep replay protection and amount/reference checks.
- **Verification:** Use provider-supplied vectors and negative tests for altered reference, amount, event ID, timestamp, and duplicate delivery.
- **Confidence:** Medium.

### SEC-018 — Public privacy and wholesale endpoints depend on optional throttling

- **Status / severity:** Configuration-dependent; Medium.
- **CWE / OWASP:** CWE-770; API4.
- **Affected files:** `app/api/privacy/requests/route.ts`, `app/api/wholesale/inquiries/route.ts`, `lib/rate-limit.ts:37-73`.
- **Evidence:** Public forms accept personal/contact data and invoke inserts/email work; their principal abuse control is the optional limiter. No independent identity verification or durable duplicate suppression was found.
- **Impact:** Spam, database growth, email abuse, and unnecessary handling of personal information.
- **Recommended remediation:** Enable/fail-closed throttling, add bounded duplicate controls and monitoring, and retain only the minimum fields needed for the workflow.
- **Verification:** Confirm limits, duplicate behavior, email quotas, and alerting under bounded synthetic load.
- **Confidence:** High for optional-control dependency.

### SEC-019 — Dependency audit reports four transitive vulnerabilities

- **Status / severity:** Confirmed supply-chain findings; one High and three Moderate in the installed dependency graph.
- **CWE / OWASP:** CWE-400/CWE-407/CWE-770; ASVS V14.
- **Affected files:** `package-lock.json`/transitive dependency graph.
- **Evidence:** `npm audit --json` reported `js-yaml` (<4.3.3, high), `@isaacs/nonrecursive-glob-match` (moderate), `minimatch` (moderate), and `semver` (moderate), with fixes available according to npm. Exact runtime reachability was not established by this static audit.
- **Impact:** Denial of service/resource exhaustion or parser/toolchain compromise depending on reachability.
- **Recommended remediation:** Review the dependency tree, upgrade via lockfile-only controlled changes, run build/test/security regression, and document any unavoidable transitive exception.
- **Verification:** Re-run `npm audit`, inspect `npm ls`, and validate production bundle/runtime reachability.
- **Confidence:** High for audit output; exploitability is dependency-path dependent.

## Controls observed but not treated as proof of security

The checkout and promotion paths perform server-side UUID, brand, pickup-location, cart-count, channel, and product-visibility checks. Checkout and POS use idempotency keys, and the Klap webhook records event fingerprints and checks payment amounts. These are positive controls, but they do not compensate for the separate findings above and require deployed integration/concurrency verification.

## Secrets/history review

No actual credentials were found in tracked files or printed during this audit. The repository tracks `.env.example` but ignores runtime `.env*` files. This is not proof that provider secret stores, Vercel history, CI logs, or old untracked files are clean; those require operator/provider-console review without disclosing values.

## Phase 2 remediation note

Application remediation has begun from commit `3989d5c`. See `SECURITY_REMEDIATION_REPORT.md` for per-finding status, verification evidence, and residual risk. The production decision remains NO-GO.

## Required next phase

Prioritize authorization contracts and database privilege compatibility, then financial transaction atomicity/reconciliation, customer privacy mutation boundaries, final-admin concurrency, brand/location isolation, and deployed security configuration. The dedicated security remediation phase should address findings; this assessment intentionally does not implement those remediations.

