-- Negative privilege/RLS regression checks. Disposable database only.
do $tests$
declare
  fn regprocedure;
begin
  if has_function_privilege('anon','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz)','execute') then
    raise exception 'anon can execute create_online_order';
  end if;
  if has_function_privilege('authenticated','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz)','execute') then
    raise exception 'authenticated can execute create_online_order';
  end if;
  if not has_function_privilege('service_role','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz)','execute') then
    raise exception 'service_role cannot execute create_online_order';
  end if;
  for fn in select p.oid::regprocedure from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in
      ('create_online_order','create_pos_order','create_payment_attempt','approve_payment',
       'record_payment_event','resolve_payment_reconciliation','consume_rate_limit',
       'maintain_payment_reconciliation_queue')
  loop
    if not exists(select 1 from pg_proc p where p.oid=fn::oid
      and p.prosecdef and exists(select 1 from unnest(coalesce(p.proconfig,ARRAY[]::text[])) config
        where replace(config,' ','')='search_path=public,pg_catalog')) then
      raise exception 'SECURITY DEFINER search_path regression in %',fn;
    end if;
  end loop;
  if not (select relrowsecurity from pg_class where oid='public.payments'::regclass) then
    raise exception 'payments RLS disabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.payment_events'::regclass) then
    raise exception 'payment_events RLS disabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.payment_reconciliation_cases'::regclass) then
    raise exception 'reconciliation RLS disabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.payment_reconciliation_runs'::regclass) then
    raise exception 'reconciliation runs RLS disabled';
  end if;
  if has_table_privilege('anon','public.payment_reconciliation_cases','select')
     or has_table_privilege('authenticated','public.payment_reconciliation_cases','select') then
    raise exception 'PostgREST can read reconciliation cases';
  end if;
  if has_table_privilege('anon','public.payment_reconciliation_audit','select')
     or has_table_privilege('authenticated','public.payment_reconciliation_audit','select') then
    raise exception 'PostgREST can read reconciliation audit';
  end if;
  if has_table_privilege('anon','public.rate_limit_buckets','select')
     or has_table_privilege('authenticated','public.rate_limit_buckets','select') then
    raise exception 'PostgREST can read rate-limit buckets';
  end if;
  if has_table_privilege('anon','public.payment_reconciliation_runs','select')
     or has_table_privilege('authenticated','public.payment_reconciliation_runs','select') then
    raise exception 'PostgREST can read reconciliation runs';
  end if;
end
$tests$;
