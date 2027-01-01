# Hanami 3B.2A permission audit

Snapshot of hanami-staging qxrqxkoxmyqptdzieyle after version 20261216000300. Hosted data came from read-only catalog queries. After columns describe the proposed hosted state pending approval. Scope covers all objects in the application schema public, including the platform event trigger. Auth internals and extension schemas are outside the application ACL change.

## Effective schema and relation rights

PUBLIC is the implicit group for every login. Each named role has a direct grant for every listed pre-change privilege. PUBLIC contributions duplicate those grants where shown. No additional memberships for anon, authenticated or service_role, all INHERIT, only service_role bypasses RLS. No column ACLs before. Effective rights were checked with has_schema_privilege, has_table_privilege, has_sequence_privilege and has_function_privilege and compared with the owner and ACL arrays. Schema owner pg_database_owner. All other owners postgres.

S means SELECT, I INSERT, U UPDATE. All includes SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER and MAINTAIN. Sequence all means SELECT, USAGE and UPDATE. Dash means none. PUBLIC stays unchanged here. Each after pair is anon then authenticated. Only the schema has CREATE as a possible schema privilege and none of these four has it.

| Object | PUBLIC | Both clients before | Clients after | Service before | Service after |
|---|---|---|---|---|---|
| admin_users | - | all | -, S | all | SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN |
| categories | - | all | -, - | all | S |
| customers | - | all | -, - | all | SIU |
| hanami_phase1_rpc_backup | - | - | -, - | - | - |
| inventory | - | all | -, - | all | S + U(active,updated_at) |
| inventory_movements | - | all | -, - | all | S |
| locations | - | all | -, - | all | S |
| order_idempotency | - | - | -, - | - | - |
| order_items | - | all | -, - | all | S |
| orders | - | all | -, - | all | S + U(status) |
| payment_events | - | - | -, - | - | - |
| payment_reconciliation_audit | - | - | -, - | SELECT | SELECT |
| payment_reconciliation_cases | - | - | -, - | SELECT | SELECT |
| payment_reconciliation_runs | - | - | -, - | SELECT | SELECT |
| payments | - | - | -, - | - | S(id,amount,status,provider_reference) |
| privacy_requests | - | all | -, - | all | SI |
| products | - | all | -, - | all | SU |
| promotion_customers | - | all | -, - | all | SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN |
| promotion_group_products | - | all | -, - | all | SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN |
| promotion_groups | - | all | -, - | all | SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN |
| promotion_products | - | all | -, - | all | S |
| promotion_redemptions | - | all | -, - | all | SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN |
| promotions | - | all | -, - | all | S |
| rate_limit_buckets | - | - | -, - | - | - |
| orders_order_number_seq | - | sequence all | -, - | sequence all | usage |
| public | usage | usage | usage, usage | usage | USAGE |

All 24 tables have RLS. Only one policy exists, `Users can read their own active admin directory row` for authenticated SELECT on admin_users with `(select auth.uid()) = user_id and active = true`. It remains in place. The other tables deny ordinary row access by default. RLS does not mediate TRUNCATE or sequence changes. The order identity uses orders_order_number_seq. Owner execution still works, service retains USAGE without setval. Catalog reads use the server inventory query with location, products and categories. No public table policy is needed.

## Function authorization by exact signature

All 45 routines are owned by postgres and pin search_path to public, pg_catalog. D runs with the owner's BYPASSRLS authority. I uses the invoking role. No individual application routine enforces the caller's JWT role or administrative membership internally. Business validation, row locks, state checks and event context are separate from caller authorization. Each entry inherits this assessment. P = PUBLIC, A = anon, B = authenticated, S = service_role. Letters denote direct EXECUTE grants. Where P occurs all roles also inherit execute through PUBLIC. After indicates the intended external allowlist, excluding owner. No client-executable definer is retained. Write includes indirect state changes. Discount computation can use temporary scratch rows, with no persisted business writes. Trigger functions modify the pending row, enforce transitions or enqueue cases. Trigger dispatch needs no client RPC grant.

| Signature | Mode | Effect | Before | After | Intended entry point or use |
|---|---|---|---|---|---|
| `_release_order_reservation(uuid, text, boolean)` | D | write | - | - | Owner helper |
| `adjust_inventory(text, uuid, integer, text)` | D | write | ABS | S | admin/inventory/route.ts:226 |
| `apply_promotion(text, jsonb, uuid, uuid, text)` | D | read | PABS | S | promotions/apply/route.ts:177 |
| `approve_payment(uuid, text, integer, timestamp with time zone)` | D | write | S | S | webhooks/klap/route.ts:101 |
| `calculate_3x2_discount(uuid, jsonb)` | D | read | ABS | - | Owner helper |
| `calculate_combo_discount(uuid, jsonb)` | D | read | ABS | - | Owner helper |
| `calculate_promotion_discount(uuid, integer)` | D | read | ABS | - | Owner helper |
| `calculate_quantity_discount(uuid, jsonb)` | D | read | PABS | - | Owner helper |
| `cancel_order(uuid)` | D | write | S | S | admin/orders/status/route.ts:144 |
| `claim_online_order_idempotency(text, text)` | D | write | S | S | Server lifecycle / operations |
| `claim_payment_reconciliation(text, integer)` | D | write | S | S | Server lifecycle / operations |
| `cleanup_rate_limit_buckets(timestamp with time zone)` | D | write | S | S | Scheduler |
| `commit_order_reservation(uuid)` | D | write | S | S | Server lifecycle / operations |
| `compensate_committed_reservation(uuid, text)` | D | write | S | S | Server lifecycle / operations |
| `consume_rate_limit(text, text, integer, integer)` | D | write | S | S | lib/rate-limit.ts:73 |
| `create_online_order(jsonb, integer, text, uuid, uuid, text, text, text)` | D | write | - | - | Legacy, unused |
| `create_online_order(jsonb, integer, text, uuid, uuid, text, text, text, text, text, timestamp with time zone)` | D | write | S | S | orders/route.ts:479 |
| `create_payment_attempt(uuid, text, timestamp with time zone)` | D | write | S | S | orders/route.ts:527 |
| `create_pos_order(jsonb, text, uuid)` | D | write | S | - | Legacy, unused |
| `create_pos_order(jsonb, text, uuid, uuid)` | D | write | S | S | admin/pos/route.ts:82 |
| `create_pos_sale(jsonb, integer, text, uuid, uuid)` | D | write | ABS | - | Legacy, unused |
| `create_product_with_inventory(text, text, text, integer, text, boolean)` | D | write | S | - | Legacy, unused |
| `create_product_with_inventory(text, text, uuid, integer, text, boolean)` | D | write | S | S | admin/products/route.ts:149 |
| `enqueue_payment_reconciliation(uuid, text, text, text, jsonb)` | D | write | S | S | Server lifecycle / operations |
| `enqueue_reconciliation_from_event()` | D | trigger | S | - | Event or row trigger |
| `enqueue_reconciliation_from_payment()` | D | trigger | S | - | Event or row trigger |
| `expire_order_reservations()` | D | write | S | S | Scheduler |
| `expire_payment(uuid)` | D | write | S | S | Server lifecycle / operations |
| `get_payment_for_provider_reference(uuid, text)` | D | read | S | S | webhooks/klap/route.ts:79 |
| `maintain_payment_reconciliation_queue(text)` | D | write | S | S | Scheduler |
| `mark_payment_unknown(uuid, text)` | D | write | S | S | orders/route.ts:601 |
| `prevent_unpaid_online_fulfillment()` | I | trigger | PABS | - | Event or row trigger |
| `record_inventory_movement(text, uuid, integer, text)` | D | write | ABS | - | Owner helper |
| `record_payment_event(text, text, text, uuid, jsonb)` | D | write | S | S | webhooks/klap/route.ts:37 |
| `record_payment_refund(uuid, text)` | D | write | S | S | Server lifecycle / operations |
| `reject_payment(uuid, text)` | D | write | S | S | orders/route.ts:596, webhooks/klap/route.ts:109 |
| `release_order_reservations(uuid, text)` | D | write | S | S | Server lifecycle / operations |
| `resolve_payment_reconciliation(uuid, text, text, text, text)` | D | write | S | S | admin/reconciliation/route.ts:42 |
| `rls_auto_enable()` | D | DDL | PABS | - | Event or row trigger |
| `save_promotion(uuid, text, text, text, integer, integer, integer, timestamp with time zone, timestamp with time zone, integer, boolean, boolean, boolean, integer, integer, uuid, text, text, text[])` | D | write | ABS | S | admin/promotions/route.ts:461 |
| `schedule_payment_reconciliation_retry(uuid, text, integer, text)` | D | write | S | S | Server lifecycle / operations |
| `set_payment_provider_reference(uuid, text)` | D | write | S | S | orders/route.ts:571 |
| `touch_payment_updated_at()` | I | trigger | PABS | - | Event or row trigger |
| `transition_payment_event(text, text, text)` | D | write | S | S | webhooks/klap/route.ts:116 |
| `validate_promotion(text, uuid, uuid, text)` | D | read | ABS | - | Owner helper |

### Findings and justification

- Critical authorization gap. create_pos_sale consumes supplied totals, item prices and names and writes a completed sale. It does lock stock rows, but does not establish provider approval or current server pricing. It is unused, so remove even service execution. The active four-argument POS RPC prices from products and locks inventory. Its existing immediate card completion behavior remains a separate V1 risk.
- High. adjust_inventory locks inventory and changes stock. Only the admin route needs it. record_inventory_movement inserts audit rows and is called by owner functions. Direct execution could falsify the movement history. save_promotion writes promotion configuration and relationships through an admin route. apply_promotion reads promotion rules via the server preview route and internal checkout logic. Keep that entry point server-only. Validation and discount helpers need no external caller.
- High. Both clients held broad table and sequence privileges. This is database authority, not evidence of a public HTTP TRUNCATE endpoint. Narrow the service account too. Status transitions cannot directly set payment fields, and the inventory availability route cannot set stock. RPCs perform transactional writes. The reconciliation admin embed requires a payment id join and three projected columns. This is a new service-only read exception requiring review. No payment write grant is added.
- High. PostgreSQL defaults exposed future objects. Medium. Overloads and trigger grants unnecessarily expanded the RPC surface. The obsolete online overload and private release helper remain owner-only. Current checkout uses eleven arguments. POS passes customer_id even if null. Product creation uses p_category_id (UUID). No current route uses the three-argument POS wrapper or text-category product entry. Existing operational payment, refund, queue and reservation entry points remain service-only for backend maintenance. Their grants are compatibility commitments, not proof of live worker usage.
- Residual. The public-first search path depends on trusted schema writers. Untrusted roles cannot create there. Temporary relation shadowing deserves separate review before giving any direct database session access. The managed rls_auto_enable event trigger keeps its owner and event behavior. Its direct EXECUTE grant is removed conditionally. Verify new table RLS after staging rollout.

## Default ACLs and role inheritance

The only application object creator observed is postgres. Global built-in PUBLIC execute for new functions is additive and cannot be removed by a schema-only revoke. The migration removes this default for future postgres functions across schemas in this database. Review any other schema creation workflow before rollout. Public-schema postgres defaults for all three named roles become empty for tables, sequences and functions. The owner keeps full rights. Future migrations must explicitly grant required service execution and reads. Managed supabase_admin defaults remain unchanged because postgres lacks membership. Do not use that creator for application DDL. Its future public objects still need an ACL audit. No other public or global default ACL entries were returned. Built-in PUBLIC has no table or sequence rights.

Raw pre-change defaults follow. r is table, S sequence, f function. PostgreSQL ACL letters arwdDxtm correspond to insert, select, update, delete, truncate, references, trigger and maintain. X is execute, U usage.

```text
supabase_admin public S {postgres=rwU/supabase_admin,anon=rwU/supabase_admin,authenticated=rwU/supabase_admin,service_role=rwU/supabase_admin}
supabase_admin public r {postgres=arwdDxtm/supabase_admin,anon=arwdDxtm/supabase_admin,authenticated=arwdDxtm/supabase_admin,service_role=arwdDxtm/supabase_admin}
supabase_admin public f {postgres=X/supabase_admin,anon=X/supabase_admin,authenticated=X/supabase_admin,service_role=X/supabase_admin}
postgres public S {postgres=rwU/postgres,anon=rwU/postgres,authenticated=rwU/postgres,service_role=rwU/postgres}
postgres public f {postgres=X/postgres,anon=X/postgres,authenticated=X/postgres,service_role=X/postgres}
postgres public r {postgres=arwdDxtm/postgres,anon=arwdDxtm/postgres,authenticated=arwdDxtm/postgres,service_role=arwdDxtm/postgres}
```

Creator role reachability from pg_has_role MEMBER follows. Superuser reachability does not imply a direct membership grant.

- postgres INHERIT, BYPASSRLS, superuser false. Reachable roles include pg_database_owner, pg_read_all_data, pg_monitor, pg_read_all_settings, pg_read_all_stats, pg_stat_scan_tables, pg_signal_backend, pg_create_subscription, authenticated, anon, service_role, supabase_privileged_role, authenticator.
- supabase_admin INHERIT, BYPASSRLS, superuser true. Reachable roles include pg_database_owner, pg_read_all_data, pg_write_all_data, pg_monitor, pg_read_all_settings, pg_read_all_stats, pg_stat_scan_tables, pg_read_server_files, pg_write_server_files, pg_execute_server_program, pg_signal_backend, pg_checkpoint, pg_maintain, pg_use_reserved_connections, pg_create_subscription, dashboard_user, postgres, authenticated, anon, service_role, supabase_privileged_role, authenticator, supabase_auth_admin, supabase_storage_admin, supabase_replication_admin, supabase_read_only_user, supabase_etl_admin, supabase_realtime_admin, pgbouncer, cli_login_postgres.

## Direct application access map

Includes nested PostgREST projections. lib/admin-role.ts and admin login use the session client. Other data calls use server credentials. Browser components consume routes. Objects without direct call sites are reached internally, by triggers or by operational SQL, or have no current caller. Scheduling is defined in supabase/hosted/expire_order_reservations.sql. No provider contract or payment behavior changes.

```text
app/api/admin/auth/login/route.ts:24 admin_users
app/api/admin/categories/route.ts:17 categories
app/api/admin/customers/route.ts:30 customers
app/api/admin/customers/route.ts:115 customers
app/api/admin/customers/route.ts:149 customers
app/api/admin/inventory/movements/route.ts:36 inventory_movements
app/api/admin/inventory/movements/route.ts:44 products
app/api/admin/inventory/route.ts:41 inventory
app/api/admin/inventory/route.ts:46 products
app/api/admin/inventory/route.ts:52 categories
app/api/admin/inventory/route.ts:130 inventory
app/api/admin/inventory/route.ts:194 inventory
app/api/admin/inventory/route.ts:226 adjust_inventory
app/api/admin/locations/route.ts:16 locations
app/api/admin/orders/status/route.ts:75 orders
app/api/admin/orders/status/route.ts:144 cancel_order
app/api/admin/orders/status/route.ts:173 orders
app/api/admin/orders/route.ts:17 orders
app/api/admin/orders/route.ts:20 customers
app/api/admin/orders/route.ts:25 order_items
app/api/admin/pos/route.ts:63 customers
app/api/admin/pos/route.ts:82 create_pos_order
app/api/admin/products/route.ts:14 categories
app/api/admin/products/route.ts:36 products
app/api/admin/products/route.ts:149 create_product_with_inventory
app/api/admin/products/route.ts:331 products
app/api/admin/promotions/route.ts:18 promotions
app/api/admin/promotions/route.ts:40 promotion_products
app/api/admin/promotions/route.ts:43 locations
app/api/admin/promotions/route.ts:461 save_promotion
app/api/admin/reconciliation/route.ts:17 payment_reconciliation_cases
app/api/admin/reconciliation/route.ts:18 payments
app/api/admin/reconciliation/route.ts:18 orders
app/api/admin/reconciliation/route.ts:18 payment_reconciliation_audit
app/api/admin/reconciliation/route.ts:42 resolve_payment_reconciliation
app/api/orders/[orderId]/route.ts:34 orders
app/api/orders/[orderId]/route.ts:44 locations
app/api/orders/route.ts:296 locations
app/api/orders/route.ts:320 customers
app/api/orders/route.ts:329 customers
app/api/orders/route.ts:372 customers
app/api/orders/route.ts:412 customers
app/api/orders/route.ts:450 orders
app/api/orders/route.ts:479 create_online_order
app/api/orders/route.ts:527 create_payment_attempt
app/api/orders/route.ts:571 set_payment_provider_reference
app/api/orders/route.ts:596 reject_payment
app/api/orders/route.ts:601 mark_payment_unknown
app/api/privacy/requests/route.ts:172 customers
app/api/privacy/requests/route.ts:200 privacy_requests
app/api/products/route.ts:49 locations
app/api/products/route.ts:69 inventory
app/api/products/route.ts:74 products
app/api/products/route.ts:81 categories
app/api/promotions/apply/route.ts:177 apply_promotion
app/api/webhooks/klap/route.ts:37 record_payment_event
app/api/webhooks/klap/route.ts:64 orders
app/api/webhooks/klap/route.ts:79 get_payment_for_provider_reference
app/api/webhooks/klap/route.ts:101 approve_payment
app/api/webhooks/klap/route.ts:109 reject_payment
app/api/webhooks/klap/route.ts:116 transition_payment_event
lib/admin-role.ts:31 admin_users
lib/rate-limit.ts:73 consume_rate_limit
```

## Validation and approval gates

Local validation on 2026-12-21 supports GO for staging after explicit approval and a fresh staging preflight. Migration seven SHA-256 is `0269DDE8C14184503C7377F866925E59C80731821D828A0AAA47F6A1390AE1BB`. All six applied hashes matched. Supabase CLI 3.5.0 was verified. The disposable runner used PostgreSQL 17 via psql. The full SQL suite passed, including default ACL probes, overloads, service transactions, concurrency and RBAC. Unit tests, TypeScript, local build and Git whitespace checks passed. ESLint reported 22 warnings and no errors.

An independent disposable PostgREST v16.6 check used loopback-only instances with fixed database roles and a synthetic auth.uid() stub. Catalog and reconciliation embeds succeeded for service_role. Reading payments.unknown_reason was denied. Both clients were denied payment and reconciliation reads. Only authenticated returned its own active membership. This checks database authorization, not JWT verification or hosted event triggers. No temporary database or test container remained.

Persistent local counts and ordered row digests matched before and after both test runs.

| Table | Rows | Digest |
|---|---:|---|
| orders | 8 | ba751ad045a5f46d5d41859f810647aa |
| order_items | 9 | 9b525f5fadd0c3d5e5016f937b98758c |
| payments | 9 | 5322fb95c01af1a5288963b87879012e |
| payment_events | 4 | 495b6d2f895f3978ad84a34f56bd86df |
| inventory_movements | 9 | 3aad616523a48d2b9472f00d47861159 |

1. Confirm the Docker endpoint is the local desktop engine and supabase_db_hanami is running. Quiesce local writers. In the existing local postgres database, use a read-only transaction to compare count and ordered whole-row digest for orders, order_items, payments, payment_events and inventory_movements before and after. Keep aggregates local. For example use the following query for each relation, replacing only the verified table identifier. Stop on missing relations or drift.
   ```sql
   begin read only;
   select count(*), md5(string_agg(md5(to_jsonb(t)::text), '' order by md5(to_jsonb(t)::text)))
   from public.orders t;
   rollback;
   ```
2. Run `npm run test:security` (calls `npm run test:sql`) using synthetic fixtures only. Require all Phase 1, resilience, fulfillment, security, concurrency and new privilege checks to pass. Confirm the unique disposable database was removed. Test synthetic checkout and POS through the local server and verify one inventory movement per purchase, duplicate retries and rejected payment release. Validate role-specific route responses and the reconciliation nested read with local PostgREST. No provider transactions.
3. Review the global postgres default change, the four-column grant, platform event trigger and service-role allowlist. Require explicit owner approval for the exact migration hash before any remote write.

## Staging-only procedure after approval

Use CLI 3.5.0. Execute one command at a time. Stop on any error, unexpected object or identity. Do not retarget the existing Hanami database. Inspect only project metadata, never credentials.

```powershell
$target = 'qxrqxkoxmyqptdzieyle'
supabase --version
supabase projects list
Get-Content supabase/.temp/project-ref
Get-FileHash supabase/migrations/*.sql
supabase migration list --remote=qxrqxkoxmyqptdzieyle
supabase db push --remote=qxrqxkoxmyqptdzieyle --dry-run
```

Require hanami-staging, organization kxubgvvibdfvqdayegvw, us-west-2, matching link and first six remote versions only. Require the seventh file alone pending and no seeds or roles. Confirm no catalog drift against the before matrix. Only after these gates and explicit migration approval, use interactive confirmation.

```powershell
supabase db push --remote=qxrqxkoxmyqptdzieyle
supabase migration list --remote=qxrqxkoxmyqptdzieyle
supabase db push --remote=qxrqxkoxmyqptdzieyle --dry-run
```

Expected seven files in order with no pending entries after deployment.

```text
00000000000000_remote_public_baseline.sql
20261215000100_customer_contact_policy.sql
20261216000010_verify_baseline_rbac.sql
20261216000100_phase1_payment_infrastructure.sql
20261216000200_allow_approved_expired_reservation_fulfillment.sql
20261216000300_phase2b_operational_resilience.sql
20261216000400_harden_legacy_database_privileges.sql
```

Repeat the effective catalog checks including has_column_privilege on orders, inventory and payments. Confirm no client EXECUTE on non-extension public functions, RLS on all application tables, unchanged policy, expected default ACLs and no new records. Inspect pg_event_trigger and its enabled state without creating hosted test objects.

### Hosted PostgREST checks after separate authorization

Use staging-only sessions and synthetic fixtures when approved. Keep tokens and service keys out of printed output. With anon, ordinary authenticated, disabled, POS and admin sessions compare GET /rest/v1/admin_users?select=role,active with the expected self-only result. Anon must fail, nonmembers and inactive users must get no rows, active members only their own. GET restricted tables with limit=0 must deny client access. Inspect each role's OpenAPI surface and verify mutation RPC execution through read-only has_function_privilege checks. Never send a mutation probe to hosted staging. Verify public /api/products with the selected synthetic location and admin inventory, orders and reconciliation GET routes for allowed and denied sessions. A missing relation or ambiguous join is a test failure. Keep service access inside server code. Exercise writes, concurrency and payment callbacks only in the local disposable environment.

### Failure handling

Stop on errors, keep preview traffic disabled, record sanitized diagnostics and re-read the remote version list. Never edit applied files, repair history automatically, restore broad defaults or reset data. If transaction failed and version seven is absent, compare effective ACLs to the before matrix before reviewing a corrected candidate. If recorded, use a separately approved forward migration naming only the missing object signature or required columns and role. Reproduce the regression locally, add a failing test, verify least privilege and repeat staging approval. If an exposure persists, keep traffic closed and prepare a targeted revoke. No destructive rollback.
