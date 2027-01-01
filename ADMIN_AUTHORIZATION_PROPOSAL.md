# Admin and POS authorization proposal

Status: implemented. The SQL migration was executed manually and the existing
administrator was seeded as one active `admin` row. The migration file remains
review-only and is not executed by the application.

## Audit evidence

- [`lib/admin-auth.ts`](./lib/admin-auth.ts) currently treats any valid
  Supabase JWT claims as administrator access.
- [`proxy.ts`](./proxy.ts) protects `/admin/*` pages from unauthenticated users,
  but only checks claims and does not check an application role. It does not
  match `/api/admin/*`; Route Handlers perform their own checks.
- Every current admin API Route Handler calls `requireAdmin()`, including the
  POS route. This gives us a centralized call site for the authorization change.
- The login page only calls `signInWithPassword`; no application signup route or
  user-editable role assignment was found.
- The live Auth database contains one active, confirmed user. No personal fields
  were retrieved or recorded. Neither `raw_app_meta_data.role` nor
  `raw_user_meta_data.role` is populated for that user.
- Supabase Auth registration/provider settings were not exposed by the
  connected database MCP tools. They must be checked in Supabase Dashboard
  before rollout; repository inspection alone cannot prove whether self-signup
  is enabled.
- The service-role client remains appropriate for server-side business data, but
  it must not be used as evidence that a caller is an administrator.

## Implemented model

Use a small, server-managed `public.admin_users` directory keyed by the immutable
`auth.users.id` UUID. Do not use `raw_user_meta_data`, `raw_app_meta_data`, email
addresses, or browser-supplied role values for authorization.

Initial roles:

- `admin`: access to all current admin dashboard and admin API routes, including
  POS.
- `pos`: access only to the POS API and the minimum POS-related resources if
  those routes are later split. Existing administrators retain POS access.

An `active` flag allows an administrator to be disabled without deleting audit
history. The directory is managed only through a controlled SQL/admin process;
normal authenticated users receive no write privileges.

## SQL migration reference

```sql
create table public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('admin', 'pos')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

alter table public.admin_users enable row level security;

revoke all on table public.admin_users from public, anon, authenticated;
grant select on table public.admin_users to authenticated;

create policy "Users can read their own active admin directory row"
  on public.admin_users
  for select
  to authenticated
  using ((select auth.uid()) = user_id);
```

The migration has been executed manually. The administrator seed was performed
separately and is intentionally not stored in this repository.

The current legitimate administrator must be assigned explicitly in a separate,
reviewed step after the table exists. Do not auto-promote every row in
`auth.users`. The assignment should use the UUID copied from Supabase Dashboard
or a controlled operator query, and the UUID must not be committed to source.

Example operator-only seed statement, to be filled in at execution time and not
stored in this repository:

```sql
insert into public.admin_users (user_id, role)
values ('<CURRENT_ADMIN_AUTH_USER_UUID>', 'admin')
on conflict (user_id) do update
set role = excluded.role,
    active = true;
```

The migration should be reviewed for the project’s existing default privileges
and naming conventions before execution. No migration file is being created or
run in this proposal stage.

## Implemented centralized application change

Replace the claims-only helper with a role-aware helper. The exact implementation
should preserve the current return shape where possible so existing Route
Handlers need minimal changes.

```ts
import { createClient } from "@/lib/supabase/server";

export type AdminRole = "admin" | "pos";

export async function requireRole(
  allowedRoles: readonly AdminRole[]
) {
  const supabase = await createClient();
  const { data, error } = await supabase.auth.getClaims();
  const userId = data?.claims?.sub;

  if (error || !userId) {
    return { supabase, authorized: false, role: null, userId: null };
  }

  const { data: access, error: accessError } = await supabase
    .from("admin_users")
    .select("role, active")
    .eq("user_id", userId)
    .eq("active", true)
    .maybeSingle();

  const role = access?.role as AdminRole | null;
  const authorized =
    !accessError &&
    role !== null &&
    allowedRoles.includes(role);

  return { supabase, authorized, role, userId };
}

export async function requireAdmin() {
  return requireRole(["admin"]);
}

export async function requirePos() {
  return requireRole(["admin", "pos"]);
}
```

Important implementation notes:

- The SSR Supabase client validates the session claims; the database directory
  supplies the authorization decision.
- The self-read RLS policy permits a user to read only their own row. It does not
  permit users to insert, update, or delete roles.
- Existing admin routes can continue calling `requireAdmin()`.
- `app/api/admin/pos/route.ts` should call `requirePos()` if POS-only accounts
  are desired; existing `admin` users remain authorized.
- All admin Route Handlers should fail closed with `401` for no session and
  `403` for a signed-in user without the required role. A small response helper
  can standardize this distinction.
- `supabaseServer` and `SUPABASE_SECRET_KEY` remain server-only and are not
  involved in deciding whether the caller is an admin.

## Implemented proxy/page protection

The proxy should retain its fast unauthenticated redirect, but should also use
the same role directory for `/admin/*` pages after the migration is seeded.
Because proxy execution has a request cookie context, the role lookup should use
the request-bound SSR client and the self-read RLS policy, not a browser client
and not user metadata.

Route Handler authorization remains mandatory even if proxy checks roles. Proxy
checks improve navigation behavior; they are not a substitute for server-route
authorization because `/api/admin/*` is not covered by the current matcher.

The login page should continue allowing password sign-in, then redirect users
without an active directory row to a generic unauthorized page or back to the
storefront. It should not reveal whether a particular email belongs to an
administrator.

## Authentication and registration configuration to verify

Before rollout, inspect Supabase Dashboard → Authentication:

1. Confirm the enabled sign-in providers needed by Hanami.
2. Confirm whether public email/password sign-up is enabled. If it is enabled,
   new users must not receive admin access automatically because authorization
   comes only from `admin_users`.
3. Confirm email confirmation and password recovery behavior.
4. Confirm the current administrator can still sign in before assigning the
   directory row.
5. Do not place a role in editable user metadata as a workaround.

The connected MCP audit found one active confirmed user and no role metadata,
but it could not read the Dashboard Auth configuration itself.

## Lockout-safe rollout and test plan

1. **Keep the current deployment unchanged.** Keep one known administrator
   session open in a separate browser while preparing the change.
2. **Create the table and policy only.** Execute the reviewed migration in a
   staging project first. Do not remove or change existing auth users.
3. **Seed the current administrator explicitly.** Verify the row using a
   non-sensitive query returning only role/active/count information.
4. **Test authorization before enforcing it in production.** In staging:
   - current admin: admin pages and every admin API route are allowed;
   - signed-in user without a row: pages are denied and APIs return `403`;
   - inactive row: denied;
   - `pos` row: POS is allowed, unrelated admin APIs are denied;
   - signed-out request: pages redirect to login and APIs return `401`;
   - forged `user_metadata.role` or `app_metadata.role`: has no effect;
   - service-role server data access still works only inside server routes.
5. **Deploy the helper and proxy changes.** Keep the old deployment available for
   rollback until the admin login, dashboard, inventory, orders, promotions,
   products, customer, and POS smoke tests pass.
6. **Do not test POS by creating production sales.** Use route-level tests,
   staging data, or an invalid empty cart to validate authorization without
   mutating inventory.
7. **Emergency recovery.** If the admin row is wrong, restore its `active` or
   `role` value using the Supabase Dashboard/controlled operator access; do not
   disable the only administrator account as part of a test.

## Files changed

- [`lib/admin-role.ts`](./lib/admin-role.ts): request-agnostic role lookup used
  by the proxy and server helper.
- [`lib/admin-auth.ts`](./lib/admin-auth.ts): centralized
  `requireRole()`, `requireAdmin()`, and `requirePos()` wrappers.
- [`proxy.ts`](./proxy.ts): role-aware page gating while retaining route-level
  checks.
- [`app/api/admin/pos/route.ts`](./app/api/admin/pos/route.ts): allows `admin`
  and `pos` roles.
- [`app/api/admin/products/route.ts`](./app/api/admin/products/route.ts): allows
  `pos` only for product reads; mutations remain admin-only.
- [`app/api/admin/customers/route.ts`](./app/api/admin/customers/route.ts):
  allows `pos` for the POS-required search/create operations.

All other admin Route Handlers continue to use `requireAdmin()`.

## Post-implementation manual checklist

- Sign in as the seeded administrator and verify `/admin`, orders, inventory,
  products, promotions, customers, and POS.
- Verify an authenticated user without an `admin_users` row cannot open admin
  pages and receives denial from admin APIs.
- Verify a `pos` user can open `/admin/pos`, read products, search/create POS
  customers, and submit POS sales in staging, but cannot access other admin
  pages or product mutations.
- Verify signed-out requests redirect to login for pages and receive denial from
  admin APIs.
- Verify forged `user_metadata.role` and `app_metadata.role` values have no
  effect.
- Confirm the seeded administrator session remains usable before any production
  deployment. Production deployment has not been performed.
