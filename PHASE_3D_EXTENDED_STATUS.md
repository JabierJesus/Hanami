# Hanami / Mirador — Extended development status

Status date: 2027-01-01
Authorized branch: `release/hanami-staging-preview`
Hosted staging: `qxrqxkoxmyqptdzieyle` (`hanami-staging`)
Preview project: `hanami-staging` / `prj_td82YR36NKd88oVZdMxK6vN0UpOg`

This document records only synthetic staging work. The original Hanami Supabase
project, `iozoibwyirnuslbhmauf`, was not targeted. No production deployment,
real payment, customer migration, master-branch change or secret value is
included here.

## Checklist

| Workstream | Classification | Evidence / remaining dependency |
| --- | --- | --- |
| 1. Phase 3D multi-brand deployment | **GO — implementation complete, final interactive browser session pending** | Phase 3D migration applied to hosted staging; synthetic catalog loaded idempotently; protected Preview deployed and both brand aliases resolve. Vercel CLI protected route smoke tests passed. A headed browser session still needs a Vercel SSO-authenticated operator context for full UI acceptance. |
| 2. Payment lifecycle correction | **GO — hosted migration applied and verified** | `20270101000200_payment_late_approval_status_correction.sql` is applied on hosted staging. Rollback-contained hosted lifecycle regression passed. |
| 3. Wholesale | **GO — implementation complete, Resend configuration pending** | Shared Spanish form and server endpoint include brand labels, validation, honeypot, rate limiting, escaped HTML, plaintext and Reply-To. No real email was sent. See `WHOLESALE_RESEND_SETUP.md`. |
| 4. Physical payment terminal research | **GO — TUU research complete, merchant/device configuration pending** | TUU Pro 2 is selected. Official Pago Remoto request/status documentation was reviewed; merchant activation, response schema and device confirmation remain pending. See `TUU_PRO2_INTEGRATION.md`. |
| 5. Production launch preparation | **GO — runbook complete, domains/DNS/production migration pending** | Domain, environment, backup, migration, operations and rollback checklist is in `PRODUCTION_LAUNCH_RUNBOOK.md`. |
| 6. UX and reliability | **GO — targeted route smoke passed, full headed UX pass pending** | Hanami and Mirador metadata, storefront routes, catalog retrieval and checkout-disabled behavior passed through the supported protected CLI path. No speculative redesign was made. |
| 7. Integrated regression | **GO — implementation complete, protected browser gate pending** | Unit, TypeScript, lint, build, terminal adapter and disposable SQL checks pass. Full browser acceptance requires process-local bypass and synthetic credentials; the reusable command is ready. |

## Repository and remote state

Provider-neutral terminal foundation commit:

`9e6b334` — `Prepare provider-neutral TUU terminal foundation`

The release branch also contains the prior multi-brand and lifecycle commits:

`645bf24` — staging fixtures and lifecycle regression; `61ffe5c` — extended
launch-readiness documentation; `5b096e1` — release-candidate branch state.
Only this release branch is in scope. No master branch operation was performed.

## Hosted migration state

The seven canonical migrations were verified as matching local and remote
hashes before the Phase 3D migration was applied:

| Version | Canonical SHA-1 |
| --- | --- |
| `00000000000000` | `5b93eedfb7c2d06432126bd4117c6946f8909ded` |
| `20261215000100` | `2c9ddd6d029a8d1bfd24ea369a467e627ab8b8` |
| `20261216000010` | `0065068b2bc5becd97aa34aedb17230309e999c7` |
| `20261216000100` | `30f586232c61131c7b24cc27764eac9484f553fd` |
| `20261216000200` | `92e88ea78be841d77d7840d66ed551466ff2f9f7` |
| `20261216000300` | `eb6534100edf480dbc500edaa7b48f58b230eba2` |
| `20261216000400` | `ecdc671c26d489b2b749198e8277ad246873ba94` |

The Phase 3D multi-brand migration applied in this workstream was:

`20270101000100_phase3d_multibrand.sql`

The following migration is applied to hosted staging and tested in both hosted
rollback-contained SQL and disposable SQL:

`20270101000200_payment_late_approval_status_correction.sql`

The terminal foundation migration is prepared, disposable-tested and **not
applied to hosted staging**:

`20270101000300_tuu_terminal_foundation.sql`

The Phase 3D hosted migration dry-run listed only its authorized migration.
The Phase 3D migration is additive: it creates `product_brand_visibility`, adds
`orders.storefront_brand` with a compatibility default, adds its constraint,
index, trigger and restricted service-role RPC. It does not drop tables, delete
rows or change canonical migration files.

## Preservation snapshots

Read-only pre-migration snapshots were captured before applying Phase 3D:

- Orders: 7; core order hash excluding the new attribution column:
  `f9973990a46054288a4de583f9bcd4c9`.
- Order items: 7; hash `f11ef41596f82d01dc86626522df46f7`.
- Payments: 6; hash `c4730cd726e813989560c891e521ae3c`.
- Payment events: 5; hash `035004678296b9a81287b8ceba1e3397`.
- Inventory: 4 rows and total stock 78; hash `ef793715b3c962d7d517bc77e0ca921e`.

Post-migration counts and hashes remained unchanged for orders, order items,
payments and payment events. The order core hash remained unchanged; the full
row hash changed only because `storefront_brand` was added. The catalog seed
added only synthetic catalog and inventory rows and did not update or delete
orders, customers, payments, reservations or existing inventory.

## Hosted synthetic catalog

The idempotent helper `supabase/hosted/seed_multibrand_catalog_only.sql` was
applied twice to `qxrqxkoxmyqptdzieyle`; the second application made no changes.

| Product | Hanami web | Mirador web | Staging Centro | Staging Norte |
| --- | --- | ---: | ---: | ---: |
| Mochi staging | yes | yes | 18 | 20 |
| Taiyaki staging | yes | no | 20 | 20 |
| Onigiri staging | yes | no | 12 | 9 |
| Mote con huesillo staging | no | yes | 0 | 15 |

This preserves one canonical mochi product with independent location inventory.
POS availability remains based on physical inventory rather than website brand
visibility.

## Preview deployment and protection

Latest Preview deployment:

- Deployment: `dpl_5CyggJpmXHfpPDLfsmPwqHhV5WdP`
- Deployment URL: `https://hanami-staging-defj9mzgd-javier-22f3.vercel.app`
- Stable Hanami alias:
  `https://hanami-staging-javier-22f3.vercel.app`
- Protected Mirador test alias:
  `https://mirador-staging-javier-22f3.vercel.app`
- Status: `READY`
- Environment: `preview`
- Protection: Vercel Authentication enabled.
- Checkout: `NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT=false` verified through
  Vercel Preview environment execution.
- Source: `9e6b334` provider-neutral terminal foundation.

Direct unauthenticated requests to both aliases returned a Vercel SSO `302`
redirect. The supported `vercel curl` command supplied the protection bypass
for read-only smoke requests without exposing or persisting a bypass secret.
No bypass variable appeared in the Preview environment listing.

## Protected Preview smoke evidence

The following checks were run against the aliases using Vercel's supported
protected CLI path:

- Hanami `/`: 200; title `Hanami | Mochis, taiyakis y más`.
- Mirador `/`: 200; title `Mote con Huesillo Mirador`.
- Hanami `/api/products` at Centro: mochi 18, onigiri 12, taiyaki 20.
- Hanami `/api/products` at Norte: mochi 20, onigiri 9, taiyaki 20.
- Mirador `/api/products` at Norte: mochi 20, mote 15.
- Anonymous `/api/admin/orders`: 401 on both brand aliases.
- Online order POST with checkout disabled: 503 and no database mutation.
- Invalid product location parameter: 400.
- `/menu`: HTTP 200 with HTTPS and `Strict-Transport-Security` headers.

These HTTP checks do not replace a headed browser test with an authenticated
Vercel SSO context. They also intentionally did not create orders, payments,
reservations, inventory movements or emails.

The hosted lifecycle test ran inside a transaction that rolled back all
synthetic rows. It verified approved reservations are not expired, fulfillment
commits once, repeated commitment is harmless, approved cancellation does not
restore stock, and late approval normalizes the synthetic expired order to
cancelled with released reservation and reconciliation evidence.

## TUU terminal implementation status

The provider-neutral foundation is implemented and disabled by default. It
enforces local-to-terminal assignment, idempotent initiation, pending/ambiguous
outcomes, approved-only inventory commitment, duplicate-commit protection and
explicit failure for unsupported operations. The mock provider is test-only and
is not imported by staff routes.

`supabase/migrations/20270101000300_tuu_terminal_foundation.sql` is additive,
passed the disposable privilege regression and remains **unapplied** to hosted
staging. It must not be applied until TUU confirms the merchant/device,
response, cancellation and reconciliation contracts.

The active POS still exposes no integrated TUU payment path. Cash and existing
manual external payment behavior remain unchanged; no terminal request or
physical payment was sent.

## Final workstream classification

| Workstream | Classification | Current boundary |
| --- | --- | --- |
| Payment lifecycle migration | **GO — complete** | `20270101000200` is applied and hosted rollback-contained lifecycle checks passed. |
| Multi-brand browser acceptance | **GO — implementation complete, external configuration pending** | Protected HTTP smoke passes; headed acceptance requires process-local Vercel bypass and synthetic account variables. |
| TUU official research | **GO — implementation complete, external configuration pending** | Official request/status endpoints and Pro 2 hardware facts are documented; merchant activation and full response contract remain open. |
| Provider-independent terminal foundation | **GO — implementation complete, external configuration pending** | Typed state machine, idempotency and mock tests pass; terminal migration is prepared only. |
| TUU adapter | **NO-GO — verified external contract blocker** | Request builders are verified, but response JSON, callback/polling, cancellation and reconciliation semantics are not sufficiently documented to approve real adapter calls. |
| POS integrated-payment UX | **GO — implementation complete, external configuration pending** | Safe Spanish states and recovery design are documented; the integrated path remains feature-disabled and inaccessible to staff. |
| Terminal database preparation | **GO — prepared, not applied** | Additive migration and disposable privilege tests pass; no hosted terminal schema change was made. |
| Tablet deployment | **GO — recommendation pending TUU confirmation** | Pro 2 hardware facts are documented; tablet purchase and OS choice remain deferred. |
| Wholesale email readiness | **GO — implementation complete, external configuration pending** | Shared form and safety controls pass; Resend domain/key configuration is still required. |
| Production launch preparation | **GO — implementation complete, external authorization pending** | Runbook covers domains, backups, migrations, staff, schedulers, monitoring and rollback; production remains untouched. |
| Final regression/deployment | **GO — code gate complete, browser gate pending** | Unit, TypeScript, ESLint, build, disposable SQL and protected Preview smoke pass; full headed browser acceptance remains gated. |

## External dependencies and exact operator actions

1. Provide or reuse a Vercel-authenticated browser context for the final headed
   UI acceptance. Keep Deployment Protection enabled; do not save browser state
   or screenshots containing credentials.
2. Before a real wholesale inquiry, verify `hanami.cl` in Resend, add only the
   DNS records Resend supplies, create a restricted API key, and configure the
   three server-only Preview variables listed in `WHOLESALE_RESEND_SETUP.md`.
3. Supply a signed Klap merchant contract/API reference for the unresolved
   cancellation and provider-rejection behavior. Keep checkout disabled until
   those contracts are confirmed.
4. Confirm TUU merchant activation, Pro 2 integration mode, terminal serials,
   full response schema, cancellation/refund behavior, reconciliation and test
   mode before enabling any TUU adapter. No provider request is currently sent.
5. Apply the prepared terminal migration only after the TUU contract and the
   separate migration approval are complete; it was not applied here.
6. For production, perform the backup/restore rehearsal, real location mapping,
   staff provisioning, domain/DNS work and explicit migration review described
   in `PRODUCTION_LAUNCH_RUNBOOK.md`.
7. For browser acceptance, supply these process-local variables to
   `npm run test:multibrand:browser`: `VERCEL_AUTOMATION_BYPASS_SECRET`,
   `HANAMI_SYNTHETIC_ADMIN_EMAIL`, `HANAMI_SYNTHETIC_ADMIN_PASSWORD`,
   `HANAMI_SYNTHETIC_POS_EMAIL` and `HANAMI_SYNTHETIC_POS_PASSWORD`.
