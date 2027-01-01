-- The reviewed public baseline already creates admin_users, its role check,
-- primary/foreign keys, active-row policy and grants. Keep this migration as
-- a fail-closed parity assertion rather than creating duplicate RBAC objects.
do $verify$
begin
  if to_regclass('public.admin_users') is null then
    raise exception 'Baseline RBAC object public.admin_users is missing';
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='admin_users'
      and column_name in ('user_id','role','active')
    group by table_schema,table_name
    having count(*)=3
  ) then
    raise exception 'Baseline RBAC columns are incomplete';
  end if;

  if not exists (
    select 1 from pg_policy
    where polrelid='public.admin_users'::regclass
      and polname='Users can read their own active admin directory row'
  ) then
    raise exception 'Baseline RBAC self-read policy is missing';
  end if;
end
$verify$;
