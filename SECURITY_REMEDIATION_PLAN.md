# Hanami Security Remediation Plan

This plan follows the Phase 1 audit. It is ordered by business impact and exploitability. Implementation status is tracked separately in `SECURITY_REMEDIATION_REPORT.md`.

Phase 2 implementation status is tracked in `SECURITY_REMEDIATION_REPORT.md`; unresolved items remain release blockers.

## P0 — production blockers

| Priority | Findings | Required outcome | Verification gate |
|---|---|---|---|
| P0.1 | SEC-002, SEC-003, SEC-004 | Replace direct employee mutations and POS location checks with narrowly scoped server/database authorization contracts. Make final-admin protection atomic. | Grant-level integration tests for anonymous, POS, admin, inactive, cross-location, cross-brand, self-promotion, and concurrent final-admin cases. |
| P0.2 | SEC-005, SEC-006 | Separate guest contact capture from authenticated customer profile changes; make POS attempt/order state durable and idempotent across every failure point. | Property/concurrency tests prove no unauthorized profile mutation and at most one sale per idempotency key, including ambiguous responses. |
| P0.3 | SEC-017 | Confirm Klap signature and canonical payload against provider documentation/test vectors; retain replay, amount, reference, and event-state checks. | Positive/negative webhook fixtures, duplicate delivery tests, key rotation test, and provider sign-off. |
| P0.4 | SEC-001 | Keep unique migration versions and add migration-history CI guard. | Local/isolated migration dry run and remote-history comparison; never apply the prepared migrations directly to production. |

## P1 — before production readiness review

| Findings | Work |
|---|---|
| SEC-007 | Redesign loyalty accrual/reversal as immutable, idempotent events with explicit reward deltas. Keep campaign disabled by default. |
| SEC-008, SEC-009 | Introduce a separate tracking token and enforce brand/location eligibility consistently in catalog, promotion, order, and POS contracts. |
| SEC-010, SEC-018 | Make sensitive rate limiting explicit and fail closed; verify distributed limiter behavior, quotas, alerting, and abuse responses in the deployed environment. |
| SEC-011, SEC-016 | Establish and test headers, CSP, cookie attributes, CSRF/origin strategy, session expiry, revocation, invite/reset, and deactivation behavior. |
| SEC-013, SEC-014, SEC-015 | Normalize public errors, make employee provisioning/audit atomic or durably compensating, and escape/parameterize customer search filters. |
| SEC-012 | Neutralize spreadsheet formula cells and add export regression tests. |
| SEC-019 | Upgrade vulnerable dependency paths and record residual exceptions with reachability analysis. |

## P2 — operational and privacy assurance

- Review data retention, customer export/deletion workflows, marketing-consent provenance, employee audit-log retention, and Chilean privacy obligations with qualified legal/privacy counsel. This report does not provide legal certification.
- Verify backups, restore tests, payment reconciliation, reservation-expiration jobs, monitoring, alerting, incident response, and recovery ownership.
- Review Vercel/CI permissions, secret rotation, deployment protection, build logs, and historical artifacts without exposing secrets.
- Add security regression suites for object-level authorization, cross-brand/location access, payment state machines, inventory race conditions, CSV exports, and rate-limit fail-open behavior.

## Release checklist

- [ ] P0 findings closed and independently reviewed.
- [ ] No migration version collision; isolated migration rehearsal completed.
- [ ] Hosted-equivalent RLS, function grants, and service-role contracts verified.
- [ ] Payment provider contract and webhook fixtures verified.
- [ ] Rate limiting, headers, cookies, CSRF/origin, and cache behavior verified in the deployed preview.
- [ ] Dependency audit reviewed with no unresolved release-blocking path.
- [ ] Privacy, backup/restore, reconciliation, monitoring, and incident-response evidence recorded.
- [ ] Security owner signs the final GO decision; this Phase 1 assessment alone remains NO-GO.

