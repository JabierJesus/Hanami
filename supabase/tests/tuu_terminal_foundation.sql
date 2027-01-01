-- Disposable checks for the prepared physical terminal foundation.
do $$
begin
  if to_regclass('public.payment_terminals') is null then
    raise exception 'payment_terminals was not created';
  end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='orders' and column_name='payment_channel'
  ) then
    raise exception 'orders.payment_channel was not created';
  end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='payments' and column_name='terminal_id'
  ) then
    raise exception 'payments.terminal_id was not created';
  end if;
  if not exists (
    select 1 from pg_index i
    join pg_class c on c.oid=i.indexrelid
    where c.relname='payments_terminal_idempotency_uq'
  ) then
    raise exception 'terminal idempotency index was not created';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.payment_terminals'::regclass) then
    raise exception 'payment_terminals RLS is disabled';
  end if;
  if has_table_privilege('anon','public.payment_terminals','select') then
    raise exception 'anon can read payment_terminals';
  end if;
  if has_table_privilege('authenticated','public.payment_terminals','select') then
    raise exception 'authenticated can read payment_terminals';
  end if;
  if not has_table_privilege('service_role','public.payment_terminals','select') then
    raise exception 'service_role cannot read payment_terminals';
  end if;
end
$$;

select 'tuu_terminal_foundation checks passed';
