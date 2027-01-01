-- Hanami admin/POS authorization directory
-- REVIEW ONLY: do not run automatically from this repository.
-- This migration creates the server-managed role directory used by the
-- proposed role-aware authorization helper.

create table public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('admin', 'pos')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

comment on table public.admin_users is
  'Server-managed authorization directory for Hanami admin and POS access.';

comment on column public.admin_users.role is
  'Application role; never sourced from user-editable Auth metadata.';

alter table public.admin_users enable row level security;

-- No anonymous or authenticated user may insert, update, or delete role rows.
-- service_role can manage/read the table server-side and bypasses RLS.
revoke all on table public.admin_users from public, anon, authenticated;

-- The authenticated user may read only their own row. This supports the
-- request-bound proxy check without making the directory generally readable.
grant select on table public.admin_users to authenticated;

create policy "Users can read their own active admin directory row"
  on public.admin_users
  for select
  to authenticated
  using ((select auth.uid()) = user_id);

-- Do not add the existing administrator seed to this file. The verified
-- administrator UUID must be copied by the operator from Supabase Dashboard
-- and inserted manually only after this migration succeeds:
--
-- insert into public.admin_users (user_id, role, active)
-- values ('<VERIFIED_ADMIN_AUTH_USER_UUID>', 'admin', true)
-- on conflict (user_id) do update
-- set role = excluded.role,
--     active = true;
