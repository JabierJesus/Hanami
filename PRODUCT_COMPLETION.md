# Product completion ledger

Feature-freeze status: internal functionality implemented for review. The local additive migrations below have not been applied to hosted or production databases. The next phase is the dedicated security audit.

## Implemented

- Administration dashboard: live revenue, order volume, average ticket, best-selling products, period/location/brand filters and CSV sales export.
- Customer management: authenticated search, profile editing, birthday, marketing consent and purchase history.
- Employee management: administrator-only invitation, admin/POS role assignment, activation/deactivation, final-administrator protection, location assignment contract and audit table. Invitations never expose passwords. POS users cannot reach the routes.
- Location management: administrator-only editing of name, address, hours, phone, active status and pickup availability. Deactivation preserves order and inventory relationships.
- Inventory: location stock, low-stock threshold, out-of-stock counts, movement history with product/reason/date filters, adjustment reasons and CSV export. Existing adjustment RPC remains transactional.
- POS: product search, category selection, customer association, persistent cart draft, persistent transaction key, duplicate recovery, ambiguous-response reconciliation state, location sales history and receipt reprinting. Existing cash, transfer and manual-card paths remain. TUU remains disabled.
- Checkout: scheduled pickup date/time uses the existing `orderTime` contract and retains server-side stock, price, promotion and idempotency validation.
- Storefronts: Hanami and Mirador remain independently branded through hostname configuration. `/contacto` is available for both brands and reads centralized contact fields. Missing operator data is surfaced as “Información por confirmar.”
- Loyalty: configurable inactive-by-default program, qualifying purchase progress, completed-order accrual, cancellation reversal, reward redemption and separate marketing consent. Duplicate accrual is prevented by order/event uniqueness and redemption is protected by row locking.

## Prepared local migrations

- `20270101000100_pos_transaction_attempts.sql`: persistent POS operation ledger for idempotency, pending, completed, failed and reconciliation-required states.
- `20270101000200_internal_operations.sql`: location contact fields, employee-location assignments, employee audit history, loyalty configuration/state/events and narrowly scoped loyalty RPCs.

Apply these only through the approved migration workflow after the security audit. They have not been applied by this work.

## Remaining external dependencies

- Confirm authoritative logos, product photographs, prices, addresses, opening hours, phone numbers and email addresses for both storefronts.
- Configure legitimate Resend credentials for wholesale/customer communications.
- Verify TUU hardware/provider activation before enabling terminal calls.
- Verify Klap provider configuration before enabling live online payment.

## Known limitations

- Existing migration application is required before the new employee, location and loyalty routes can operate against a database that lacks those tables/columns.
- POS receipt reprinting uses the browser print dialog; a fiscal printer integration is not included.
- Loyalty rules are configurable, but no campaign is active by default and no automatic marketing automation is included.
- Visual review was completed through source/build checks; interactive device-by-device acceptance remains part of the security and release review phase.

## Operating notes

- Administrators use **Equipo**, **Locales**, **Inventario**, **Clientes**, **Fidelización**, and **Ventas del local** from the administration navigation.
- POS staff can leave a cart, refresh, and return to the same transaction draft. If the network response is ambiguous, the same key is retained and the UI offers status review; it never generates a new key automatically.
- Inventory adjustments require a reason and continue through the existing transactional RPC.

## Freeze checklist

- Unit tests: pass.
- TypeScript: pass.
- ESLint: pass with existing non-blocking warnings when run without `--quiet`.
- Production build: required after the final changes and expected to be run before merge.
- Hosted migrations: not applied.
- Production deployment: not performed.
- Live payments: not enabled.
- Security audit: next phase.
