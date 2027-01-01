# Hanami Operational Runbook

Runbook for Hosted Staging and future production operations. It does not
authorize production Klap, direct SQL state changes, or unverified payment
approval.

## Unknown payments

1. Open **Admin > Reconciliación** and locate the `unknown_payment` case.
2. Do not retry checkout, approve the payment, or release inventory.
3. Confirm the internal payment ID, order ID, amount and provider reference
   using server logs and the payment ledger only.
4. Query Klap only when an official authenticated status contract is available.
   The current public documentation does not provide one, so use manual review.
5. Resolve or escalate the case with evidence and an audit note. The UI never
   changes payment status.

## Failed webhooks

- Inspect sanitized correlation ID, route, status, provider code and event key.
- Invalid or missing signatures remain 401; unknown references remain 404;
  amount mismatches remain rejected.
- Provider retries are safe because `payment_events.event_key` is unique.
- Do not disable signature verification or replay a body manually.

## Late approvals and duplicate charges

- `late_approved` means Klap evidence arrived after the order was no longer
  fulfillable or after another verified approval. It requires reconciliation.
- A second verified charge is retained as financial evidence and cannot grant a
  second fulfillment approval.
- Escalate duplicate charges for provider refund handling; never simulate a
  refund in Hanami.

## Expired reservations

- The scheduled worker calls `public.expire_order_reservations()` once per
  minute and uses row locks with `SKIP LOCKED`.
- Approved or already fulfilled reservations are not released by expiration.
- A pending/rejected unpaid reservation is released atomically with inventory
  movements and promotion rollback.
- Monitor scheduler run history and orders still past their deadline.

## Klap or Supabase outage

- Klap 4xx during order creation rejects the attempt; ambiguous 5xx/network
  outcomes become `unknown` and block blind retry.
- Supabase rate-limiter failure fails closed for protected application routes
  with HTTP 503 and `Retry-After`.
- Valid Klap notifications are not rate-limited; invalid signature attempts are
  limited separately so provider retries are not blocked.
- Preserve logs, payment events and unknown states for later reconciliation.

## Backups and restoration

- Hosted operators must verify Supabase point-in-time recovery/backups before
  accepting staging traffic.
- Restore into a separate project first, validate migrations, RLS, RPC grants,
  payment ledger and inventory counts, then obtain approval for cutover.
- Never restore over production as an experiment and never edit migration
  history to repair a failed deployment.

## Refunds

Klap's public developer pages reviewed by the project do not publish the
authenticated refund endpoint, schema, idempotency behavior or credential
requirements. Hanami therefore has no refund button or fake refund adapter.
Obtain and review the official contract, then implement a server-only,
audited, idempotent workflow with operator approval.

## Operational commands

`GET /api/health` is a non-sensitive liveness check. It reveals no environment,
database, provider or credential details. Dependency readiness must be checked
through sanitized server logs and controlled operator probes, not by exposing
Supabase or Klap diagnostics publicly.

```powershell
npm test
npm run test:sql
npx tsc --noEmit
npm run lint
npm run build
```

`npm run test:sql` creates and drops only `hanami_phase2b_ci`; it does not reset
the current local staging database.

## Validation status and scheduler configuration

On 2026-12-16, Docker disposable validation passed for the complete migration
chain, Phase 1 tests, Phase 2B tests, security regression tests and concurrent
rate-limit calls. The local database and order #8 were verified unchanged with
read-only queries afterward.

The hosted SQL helper schedules reservation expiration, rate-limit bucket
cleanup and `maintain_payment_reconciliation_queue()`. The reconciliation job
only recovers abandoned claims and escalates stale cases; it does not increment
attempts without a real operation, query Klap or approve payments. Provider
verification remains manual until an official Klap contract exists.

The setup is intentionally not applied remotely in this phase. After creating
Hosted Staging, verify `cron.job` and `cron.job_run_details` for all three jobs.
