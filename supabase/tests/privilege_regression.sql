-- Synthetic fixtures only. Abort before any DDL outside the isolated runner.
begin;
do $guard$
begin
  if current_database() !~ '^hanami_phase2b_ci_[0-9a-f]{32}$' then
    raise exception 'Disposable database required';
  end if;
end
$guard$;

create table public.acl_probe(id integer);
create sequence public.acl_probe_seq;
create function public.acl_probe_fn() returns int language sql as 'select 1';

do $test$
declare
  client text;
  obj record;
  privilege_list text := 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER';
  allowed regprocedure[] := array[
    'public.adjust_inventory(text, uuid, integer, text)'::regprocedure,
    'public.apply_promotion(text, jsonb, uuid, uuid, text)'::regprocedure,
    'public.approve_payment(uuid, text, integer, timestamp with time zone)'::regprocedure,
    'public.cancel_order(uuid)'::regprocedure,
    'public.claim_online_order_idempotency(text, text)'::regprocedure,
    'public.claim_payment_reconciliation(text, integer)'::regprocedure,
    'public.cleanup_rate_limit_buckets(timestamp with time zone)'::regprocedure,
    'public.commit_order_reservation(uuid)'::regprocedure,
    'public.compensate_committed_reservation(uuid, text)'::regprocedure,
    'public.consume_rate_limit(text, text, integer, integer)'::regprocedure,
    'public.create_online_order(jsonb, integer, text, uuid, uuid, text, text, text, text, text, timestamp with time zone)'::regprocedure,
    'public.create_online_order_for_brand(jsonb, integer, text, uuid, uuid, text, text, text, text, text, text, timestamp with time zone)'::regprocedure,
    'public.create_payment_attempt(uuid, text, timestamp with time zone)'::regprocedure,
    'public.create_pos_order(jsonb, text, uuid, uuid)'::regprocedure,
    'public.create_product_with_inventory(text, text, uuid, integer, text, boolean)'::regprocedure,
    'public.enqueue_payment_reconciliation(uuid, text, text, text, jsonb)'::regprocedure,
    'public.expire_order_reservations()'::regprocedure,
    'public.expire_payment(uuid)'::regprocedure,
    'public.get_payment_for_provider_reference(uuid, text)'::regprocedure,
    'public.maintain_payment_reconciliation_queue(text)'::regprocedure,
    'public.mark_payment_unknown(uuid, text)'::regprocedure,
    'public.record_payment_event(text, text, text, uuid, jsonb)'::regprocedure,
    'public.record_payment_refund(uuid, text)'::regprocedure,
    'public.reject_payment(uuid, text)'::regprocedure,
    'public.release_order_reservations(uuid, text)'::regprocedure,
    'public.resolve_payment_reconciliation(uuid, text, text, text, text)'::regprocedure,
    'public.save_promotion(uuid, text, text, text, integer, integer, integer, timestamp with time zone, timestamp with time zone, integer, boolean, boolean, boolean, integer, integer, uuid, text, text, text[])'::regprocedure,
    'public.schedule_payment_reconciliation_retry(uuid, text, integer, text)'::regprocedure,
    'public.set_payment_provider_reference(uuid, text)'::regprocedure,
    'public.transition_payment_event(text, text, text)'::regprocedure
    ,'public.employee_can_access_location(uuid, uuid)'::regprocedure
    ,'public.get_employee_memberships(uuid[])'::regprocedure
    ,'public.create_employee_membership(uuid, uuid, text, uuid[])'::regprocedure
    ,'public.update_employee_membership(uuid, uuid, text, boolean, uuid[])'::regprocedure
    ,'public.create_pos_transaction(uuid, jsonb, text, uuid, uuid, text, text)'::regprocedure
    ,'public.accrue_loyalty_for_order(uuid)'::regprocedure
    ,'public.reverse_loyalty_for_order(uuid)'::regprocedure
    ,'public.redeem_loyalty_reward(uuid, text)'::regprocedure
    ,'public.apply_promotion_for_brand(text, jsonb, uuid, uuid, text, text)'::regprocedure
    ,'public.record_customer_marketing_consent(uuid, text, boolean, text, jsonb)'::regprocedure
    ,'public.withdraw_customer_marketing_consent(uuid, text, text)'::regprocedure
    ,'public.preview_marketing_campaign(uuid)'::regprocedure
    ,'public.issue_campaign_coupon(uuid, uuid)'::regprocedure
    ,'public.issue_campaign_coupon_event(uuid, uuid, text)'::regprocedure
    ,'public.enqueue_marketing_campaign(uuid, text)'::regprocedure
    ,'public.enqueue_marketing_recipient_for_event(uuid, uuid, text, text)'::regprocedure
    ,'public.claim_email_outbox(integer)'::regprocedure
  ];
begin
  if current_setting('server_version_num')::int >= 170000 then
    privilege_list := privilege_list || ',MAINTAIN';
  end if;
  foreach client in array array['anon','authenticated','service_role'] loop
    if has_table_privilege(client,'public.acl_probe','SELECT,'||privilege_list)
       or has_sequence_privilege(client,'public.acl_probe_seq','USAGE,SELECT,UPDATE')
       or has_function_privilege(client,'public.acl_probe_fn()','EXECUTE')
       or not has_schema_privilege(client,'public','USAGE')
       or has_schema_privilege(client,'public','CREATE') then
      raise exception 'Unsafe defaults or schema grants for %',client;
    end if;
    for obj in select oid,oid::regprocedure as signature from pg_proc p
      where pronamespace='public'::regnamespace and not exists (
        select from pg_depend d where d.classid='pg_proc'::regclass
        and d.objid=p.oid and d.deptype='e')
    loop
      if has_function_privilege(client,obj.oid,'EXECUTE') is distinct from
         (client='service_role' and obj.signature=any(allowed)) then
        raise exception 'Unexpected execution rights for % on %',client,obj.signature;
      end if;
    end loop;
    if client='service_role' then continue; end if;
    for obj in select oid,relname,relrowsecurity from pg_class
      where relnamespace='public'::regnamespace and relkind in ('r','p')
    loop
      if has_table_privilege(client,obj.oid,privilege_list)
         or has_any_column_privilege(client,obj.oid,'INSERT,UPDATE,REFERENCES')
         or has_any_column_privilege(client,obj.oid,'SELECT') is distinct from
            (client='authenticated' and obj.relname='admin_users')
         or (obj.relname<>'acl_probe' and not obj.relrowsecurity) then
        raise exception 'Unexpected table access or missing RLS for % on %',client,obj.relname;
      end if;
    end loop;
    if has_sequence_privilege(client,'public.orders_order_number_seq','USAGE,SELECT,UPDATE') then
      raise exception 'Unexpected order sequence access for %',client;
    end if;
  end loop;
  if not has_sequence_privilege('service_role','public.orders_order_number_seq','USAGE')
     or has_column_privilege('service_role','public.inventory','stock','UPDATE')
     or has_column_privilege('service_role','public.orders','payment_status','UPDATE')
     or has_any_column_privilege('service_role','public.payments','UPDATE,INSERT')
     or has_table_privilege('service_role','public.payments','SELECT,DELETE,TRUNCATE') then
    raise exception 'Backend financial privilege mismatch';
  end if;
end
$test$;

-- Replace only the disposable auth stub and emulate a verified JWT identity.
create or replace function auth.uid() returns uuid language sql stable
  as $$select current_setting('request.jwt.claim.sub',true)::uuid$$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;
insert into auth.users(id) values
('eeeeeeee-0000-4000-8000-000000000001'), ('eeeeeeee-0000-4000-8000-000000000002');
insert into public.admin_users(user_id,role,active) values
('eeeeeeee-0000-4000-8000-000000000001','pos',true),
('eeeeeeee-0000-4000-8000-000000000002','admin',true);
set local request.jwt.claim.sub='eeeeeeee-0000-4000-8000-000000000001';
set local role authenticated;
do $self$
begin
  if (select count(*) from public.admin_users)<>1 or
     not exists(select from public.admin_users where user_id=auth.uid() and active and role='pos')
  then raise exception 'Self lookup or isolation failed'; end if;
end
$self$;
reset role;
update public.admin_users set active=false where user_id=auth.uid();
set local role authenticated;
do $inactive$
begin
  if exists(select from public.admin_users) then raise exception 'Inactive membership visible'; end if;
end
$inactive$;
reset role;
set local role service_role;
do $catalog$
begin
  if not exists(select from public.inventory i join public.products p on p.id=i.product_id
      join public.locations l on l.id=i.location_id join public.categories c on c.id=p.category_id
      where i.active and p.active and l.active) then
    raise exception 'Catalog inaccessible';
  end if;
end
$catalog$;
select p.id,p.amount,p.status,p.provider_reference from public.payment_reconciliation_cases c
  join public.payments p on p.id=c.payment_id limit 0;
update public.orders set status=status where false;
update public.inventory set active=active,updated_at=updated_at where false;
do $transactions$
declare
  loc uuid := '10000000-0000-1000-8000-000000000001';
  cart jsonb := '[{"product":{"id":"staging-mochi-001"},"quantity":1}]';
  initial_stock integer;
  online jsonb;
  sale jsonb;
begin
  select stock into strict initial_stock from public.inventory
    where location_id=loc and product_id='staging-mochi-001';
  online := public.create_online_order(cart,1,'tarjeta',loc,null,'retiro',null,null,
    'privilege-test-key-001','synthetic-request',null);
  sale := public.create_pos_order(cart,'efectivo',loc,null::uuid);
  if (online->>'success')::boolean is not true or (sale->>'success')::boolean is not true
     or (online->>'subtotal')::int is distinct from 1500
     or (sale->>'total')::int is distinct from 1500
     or (select stock from public.inventory where location_id=loc and product_id='staging-mochi-001')
        is distinct from initial_stock-2 then
    raise exception 'Service checkout, POS or shared inventory regression';
  end if;
end
$transactions$;
reset role;
rollback;
