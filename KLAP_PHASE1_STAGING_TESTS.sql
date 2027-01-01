-- Hanami Phase 1 staging tests
-- REVIEW/EXECUTE ONLY AGAINST A DEDICATED STAGING DATABASE.
-- This script rolls back its data. It requires the Phase 1 migration first.
-- It does not call Klap or invent provider fields.
--
-- Concurrent inventory test instructions are at the end because PostgreSQL
-- concurrency requires two independent sessions.

begin;

do $tests$
declare
  v_product_id text;
  v_location_id uuid;
  v_cart jsonb;
  v_first jsonb;
  v_second jsonb;
  v_replay jsonb;
  v_order_id uuid;
  v_second_order_id uuid;
  v_payment public.payments%rowtype;
  v_second_payment public.payments%rowtype;
  v_retry public.payments%rowtype;
  v_late public.payments%rowtype;
  v_event public.payment_events%rowtype;
  v_pos jsonb;
  v_stock_before integer;
  v_stock_after integer;
  v_gate_rejected boolean;
  v_method text;
  v_fingerprint text := 'staging-phase1-fingerprint';
  v_key text := 'staging-order-' || replace(gen_random_uuid()::text,'-','');
begin
  select i.product_id,i.location_id into v_product_id,v_location_id
  from public.inventory i
  join public.products p on p.id=i.product_id
  where p.active and i.active and i.stock >= 3
  order by i.product_id
  limit 1;

  if v_product_id is null then
    raise exception 'Staging fixture required: active inventory with stock >= 3';
  end if;

  v_cart := jsonb_build_array(jsonb_build_object(
    'product',jsonb_build_object('id',v_product_id,'name','staging fixture'),
    'quantity',1,'option',null));
  select stock into v_stock_before from public.inventory
  where product_id=v_product_id and location_id=v_location_id;

  -- Duplicate request/idempotency replay.
  v_first := public.create_online_order(
    p_cart=>v_cart,p_total=>999999,p_payment_method=>'tarjeta',
    p_location_id=>v_location_id,p_customer_id=>null,p_order_type=>'retiro',
    p_order_time=>null,p_promotion_code=>null,p_idempotency_key=>v_key,
    p_request_fingerprint=>v_fingerprint);
  if (v_first->>'success')::boolean is not true
     or v_first->>'orderId' is null
     or v_first->>'orderNumber' is null
     or v_first->>'subtotal' is null
     or v_first->>'discount' is null
     or v_first->>'total' is null then
    raise exception 'Online order response contract changed';
  end if;
  v_replay := public.create_online_order(
    p_cart=>v_cart,p_total=>1,p_payment_method=>'tarjeta',
    p_location_id=>v_location_id,p_customer_id=>null,p_order_type=>'retiro',
    p_order_time=>null,p_promotion_code=>null,p_idempotency_key=>v_key,
    p_request_fingerprint=>v_fingerprint);

  if coalesce((v_replay->>'replayed')::boolean,false) is not true
     or v_first->>'orderId' <> v_replay->>'orderId' then
    raise exception 'Duplicate request was not replayed idempotently';
  end if;

  v_gate_rejected:=false;
  begin
    perform public.create_online_order(
      p_cart=>v_cart,p_total=>1,p_payment_method=>'tarjeta',
      p_location_id=>v_location_id,p_customer_id=>null,p_order_type=>'retiro',
      p_order_time=>null,p_promotion_code=>null,p_idempotency_key=>v_key,
      p_request_fingerprint=>'different-fingerprint');
  exception when others then
    v_gate_rejected:=true;
  end;
  if not v_gate_rejected then
    raise exception 'Idempotency fingerprint conflict was accepted';
  end if;

  v_order_id := (v_first->>'orderId')::uuid;
  v_payment := public.create_payment_attempt(
    v_order_id,'staging-payment-' || replace(gen_random_uuid()::text,'-',''),
    now()+interval '10 minutes');

  -- A timeout/network ambiguity is not a definitive rejection. The reservation
  -- remains held and a retry is blocked until provider verification or explicit
  -- reconciliation establishes a definitive outcome.
  v_payment := public.mark_payment_unknown(v_payment.id,'simulated network timeout');
  v_gate_rejected:=false;
  begin
    perform public.create_payment_attempt(
      v_order_id,'staging-unknown-retry-' || replace(gen_random_uuid()::text,'-',''),
      now()+interval '10 minutes');
  exception when others then
    v_gate_rejected:=true;
  end;
  if not v_gate_rejected then
    raise exception 'Unknown payment outcome incorrectly allowed an automatic retry';
  end if;
  if (select stock from public.inventory
      where product_id=v_product_id and location_id=v_location_id) <> v_stock_before-1
     or v_payment.status <> 'unknown'
     or not v_payment.requires_reconciliation then
    raise exception 'Unknown payment outcome changed reservation state incorrectly';
  end if;

  -- Provider verification may complete an unknown payment normally while the
  -- order remains pending and its reservation is still valid. This must not
  -- consume the late_approved state.
  v_second := public.create_online_order(
      p_cart=>v_cart,p_total=>1,p_payment_method=>'tarjeta',
      p_location_id=>v_location_id,p_customer_id=>null,p_order_type=>'retiro',
      p_order_time=>null,p_promotion_code=>null,
      p_idempotency_key=>'staging-unknown-valid-' || replace(gen_random_uuid()::text,'-',''),
      p_request_fingerprint=>'staging-unknown-valid-fingerprint');
  v_second_order_id := (v_second->>'orderId')::uuid;
  v_second_payment := public.create_payment_attempt(
      v_second_order_id,'staging-unknown-valid-payment',now()+interval '10 minutes');
  v_second_payment := public.mark_payment_unknown(
      v_second_payment.id,'simulated network timeout');
  v_second_payment := public.approve_payment(
      v_second_payment.id,'staging-verified-after-unknown',v_second_payment.amount,now());
  if v_second_payment.status <> 'approved'
     or v_second_payment.requires_reconciliation
     or (select payment_status from public.orders where id=v_second_order_id) <> 'approved' then
    raise exception 'Valid unknown-to-approved transition was not a normal approval';
  end if;

  -- A separately verified definitive rejection authorizes a deliberate retry.
  v_payment := public.reject_payment(v_payment.id,'simulated provider rejection verified');
  perform public.reject_payment(v_payment.id,'staging rejection');
  v_retry := public.create_payment_attempt(
    v_order_id,'staging-payment-' || replace(gen_random_uuid()::text,'-',''),
    now()+interval '10 minutes');

  if v_retry.status <> 'pending' then
    raise exception 'Rejected payment retry did not become pending';
  end if;
  if (select stock from public.inventory
      where product_id=v_product_id and location_id=v_location_id) <> v_stock_before-2 then
    raise exception 'Rejected retry released or deducted inventory incorrectly';
  end if;

  -- Verified approval must reject an amount mismatch and then accept the
  -- server-calculated amount.
  v_gate_rejected:=false;
  begin
    perform public.approve_payment(
      v_retry.id,'staging-wrong-amount',v_retry.amount+1,now());
  exception when others then
    v_gate_rejected:=true;
  end;
  if not v_gate_rejected then
    raise exception 'Mismatched verified amount was accepted';
  end if;
  v_retry := public.approve_payment(
    v_retry.id,'staging-approved-reference',v_retry.amount,now());
  if v_retry.status <> 'approved' then
    raise exception 'Payment approval transition failed';
  end if;

  -- A second independently verified charge is retained as financial evidence
  -- but must not create a second fulfillment approval.
  v_payment := public.approve_payment(
    v_payment.id,'staging-duplicate-charge-reference',v_payment.amount,now());
  if v_payment.status <> 'late_approved'
     or not v_payment.requires_reconciliation
     or not exists(select 1 from public.payments
                   where order_id=v_order_id and status='approved') then
    raise exception 'Duplicate verified charge was not reconciled safely';
  end if;

  -- Event replay is idempotent; a reused event key with changed identity or
  -- payload is retained as a reconciliation issue rather than discarded.
  v_event := public.record_payment_event(
    'staging-event-' || replace(gen_random_uuid()::text,'-',''),
    'payment.approved','staging-payload',v_retry.id,'{}'::jsonb);
  v_event := public.record_payment_event(
    v_event.event_key,'payment.approved','staging-payload',v_retry.id,'{}'::jsonb);
  if v_event.processing_status <> 'received' then
    raise exception 'Identical payment event replay was not idempotent';
  end if;
  v_event := public.record_payment_event(
    v_event.event_key,'payment.rejected','changed-payload',v_retry.id,'{}'::jsonb);
  if v_event.processing_status <> 'needs_reconciliation' then
    raise exception 'Conflicting payment event was not reconciled';
  end if;
  v_event := public.transition_payment_event(
    v_event.event_key,'applied',null);
  if v_event.processing_status <> 'needs_reconciliation' then
    raise exception 'Reconciliation event was allowed to transition to applied';
  end if;

  -- Paid cancellation does not restore inventory automatically. Refund and
  -- inventory compensation are separate authorized transitions.
  perform public.cancel_order(v_order_id);
  if not exists(select 1 from public.orders
                where id=v_order_id and status='cancelled'
                  and reservation_status='committed'
                  and payment_status='approved') then
    raise exception 'Paid cancellation incorrectly changed financial or inventory state';
  end if;
  if (select stock from public.inventory
      where product_id=v_product_id and location_id=v_location_id) <> v_stock_before-2 then
    raise exception 'Paid cancellation restored inventory without authorization';
  end if;
  perform public.record_payment_refund(v_retry.id,'staging refund');
  perform public.compensate_committed_reservation(v_order_id,'staging authorized compensation');
  if (select stock from public.inventory
      where product_id=v_product_id and location_id=v_location_id) <> v_stock_before-1 then
    raise exception 'Explicit inventory compensation did not restore stock';
  end if;

  -- Late approval is persisted for reconciliation and cannot fulfill the order.
  -- Move the test attempt's timestamps into the past so the normal expiration
  -- transition can be exercised without waiting for a worker schedule.
  v_key := 'staging-late-' || replace(gen_random_uuid()::text,'-','');
  v_first := public.create_online_order(
    p_cart=>v_cart,p_total=>999999,p_payment_method=>'tarjeta',
    p_location_id=>v_location_id,p_customer_id=>null,p_order_type=>'retiro',
    p_order_time=>null,p_promotion_code=>null,p_idempotency_key=>v_key,
    p_request_fingerprint=>v_key);
  v_order_id := (v_first->>'orderId')::uuid;
  v_late := public.create_payment_attempt(
    v_order_id,'staging-late-payment-' || replace(gen_random_uuid()::text,'-',''),
    now()+interval '10 minutes');
  update public.payments
  set created_at=now()-interval '2 minutes',expires_at=now()-interval '1 minute'
  where id=v_late.id;
  v_late := public.expire_payment(v_late.id);
  if v_late.status <> 'expired' then
    raise exception 'Payment expiration transition failed';
  end if;
  v_late := public.approve_payment(
    v_late.id,'staging-late-reference',v_late.amount,now());
  if v_late.status <> 'late_approved'
     or not v_late.requires_reconciliation
     or exists(select 1 from public.orders
               where id=v_order_id
                 and (payment_status='approved' or status in ('preparing','ready','completed'))) then
    raise exception 'Late approval was not persisted safely';
  end if;

  -- Executable zero-total lifecycle: a fully discounted order does not create
  -- a provider attempt, but its inventory reservation still expires safely.
  insert into public.promotions(
    id,code,name,type,discount_value,minimum_purchase,max_discount,
    starts_at,expires_at,usage_limit,one_per_customer,automatic,active,
    buy_quantity,free_quantity,location_id,channel,description,usage_count)
  values(
    '50000000-0000-0000-0000-000000000001','STAGING100','Staging full discount',
    'percentage',100,0,null,now()-interval '1 minute',now()+interval '1 day',
    10,false,false,true,null,null,null,'online','Synthetic zero-total fixture',0)
  on conflict (id) do nothing;
  insert into public.promotion_products(promotion_id,product_id)
  values('50000000-0000-0000-0000-000000000001',v_product_id)
  on conflict do nothing;
  v_key := 'staging-zero-' || replace(gen_random_uuid()::text,'-','');
  v_first := public.create_online_order(
    p_cart=>v_cart,p_total=>999999,p_payment_method=>'tarjeta',
    p_location_id=>v_location_id,p_customer_id=>null,p_order_type=>'retiro',
    p_order_time=>null,p_promotion_code=>'STAGING100',p_idempotency_key=>v_key,
    p_request_fingerprint=>v_key);
  v_order_id := (v_first->>'orderId')::uuid;
  if (v_first->>'total')::integer<>0
     or not exists(select 1 from public.orders
                   where id=v_order_id and payment_status='not_required'
                     and reservation_status='reserved') then
    raise exception 'Zero-total order lifecycle was not initialized correctly';
  end if;
  update public.orders
  set reservation_expires_at=now()-interval '1 minute'
  where id=v_order_id;
  perform public.expire_order_reservations();
  if not exists(select 1 from public.orders
                where id=v_order_id and status='cancelled'
                  and payment_status='not_required'
                  and reservation_status='released') then
    raise exception 'Zero-total expiration policy failed';
  end if;

  -- An order may expire even when no payment attempt was created. The worker
  -- must release that orphaned reservation exactly once.
  v_key := 'staging-orphan-' || replace(gen_random_uuid()::text,'-','');
  v_first := public.create_online_order(
    p_cart=>v_cart,p_total=>999999,p_payment_method=>'tarjeta',
    p_location_id=>v_location_id,p_customer_id=>null,p_order_type=>'retiro',
    p_order_time=>null,p_promotion_code=>null,p_idempotency_key=>v_key,
    p_request_fingerprint=>v_key);
  v_order_id := (v_first->>'orderId')::uuid;
  v_gate_rejected:=false;
  begin
    update public.orders set status='preparing' where id=v_order_id;
  exception when others then
    v_gate_rejected:=true;
  end;
  if not v_gate_rejected then
    raise exception 'Released/expired reservation entered fulfillment';
  end if;
  update public.orders
  set reservation_expires_at=now()-interval '1 minute'
  where id=v_order_id;
  perform public.expire_order_reservations();
  if not exists(select 1 from public.orders
                where id=v_order_id and reservation_status='released') then
    raise exception 'Expired reservation was not released';
  end if;
  select stock into v_stock_after from public.inventory
  where product_id=v_product_id and location_id=v_location_id;
  perform public.expire_order_reservations();
  if (select stock from public.inventory
      where product_id=v_product_id and location_id=v_location_id) is distinct from v_stock_after then
    raise exception 'Repeated expiration changed inventory twice';
  end if;
  v_gate_rejected:=false;
  begin
    update public.orders set status='preparing' where id=v_order_id;
  exception when others then
    v_gate_rejected:=true;
  end;
  if not v_gate_rejected then
    raise exception 'Released reservation entered fulfillment';
  end if;

  foreach v_method in array array['efectivo','tarjeta','transferencia'] loop
    v_pos := public.create_pos_order(v_cart,v_method,v_location_id,null::uuid);
    if (v_pos->>'success')::boolean is not true
       or not exists(select 1 from public.orders
                     where id=(v_pos->>'orderId')::uuid
                       and order_channel='pos'
                       and payment_method=v_method
                       and payment_status='not_required') then
      raise exception 'POS payment-method regression failed for %',v_method;
    end if;
  end loop;

  raise notice 'Phase 1 serial staging tests passed';
end
$tests$;

rollback;

-- Privilege and overload assertions. Run as a staging owner/admin; these are
-- read-only catalog checks and exercise the anon/authenticated/service_role
-- privilege model without switching the executing session's role.
do $privileges$
begin
  if has_function_privilege('anon','public._release_order_reservation(uuid,text,boolean)','EXECUTE')
     or has_function_privilege('authenticated','public._release_order_reservation(uuid,text,boolean)','EXECUTE')
     or has_function_privilege('service_role','public._release_order_reservation(uuid,text,boolean)','EXECUTE') then
    raise exception 'Internal reservation helper is executable by an application role';
  end if;
  if has_function_privilege('anon','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text)','EXECUTE')
     or has_function_privilege('authenticated','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text)','EXECUTE')
     or has_function_privilege('service_role','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text)','EXECUTE') then
    raise exception 'Obsolete online RPC remains executable';
  end if;
  if not has_function_privilege('service_role','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz)','EXECUTE')
     or has_function_privilege('anon','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz)','EXECUTE')
     or has_function_privilege('authenticated','public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz)','EXECUTE') then
    raise exception 'Online RPC privilege model is incorrect';
  end if;
  if has_table_privilege('service_role','public.payments','INSERT')
     or has_table_privilege('service_role','public.payments','UPDATE')
     or has_table_privilege('service_role','public.payments','DELETE')
     or has_table_privilege('service_role','public.payment_events','INSERT')
     or has_table_privilege('service_role','public.payment_events','UPDATE')
     or has_table_privilege('service_role','public.order_idempotency','INSERT') then
    raise exception 'Direct service_role table mutation grant remains';
  end if;
  if to_regprocedure('public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text)') is null
     or to_regprocedure('public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz)') is null then
    raise exception 'Expected online RPC overloads are not present';
  end if;
  raise notice 'Privilege and overload assertions passed';
end
$privileges$;

-- ---------------------------------------------------------------------------
-- Concurrent inventory test: run these two statements in separate sessions
-- at the same time with the same staging product/location fixture.
-- Both calls use different idempotency keys. Exactly one may reserve the last
-- available unit; the other must fail atomically with no negative stock.
--
-- select public.create_online_order(
--   p_cart=>jsonb_build_array(jsonb_build_object(
--     'product',jsonb_build_object('id','<PRODUCT_ID>'),'quantity',1)),
--   p_total=>0,p_payment_method=>'tarjeta',p_location_id=>'<LOCATION_ID>',
--   p_order_type=>'retiro',p_idempotency_key=>'concurrent-a-<UUID>',
--   p_request_fingerprint=>'concurrent-a-fingerprint');
--
-- select public.create_online_order(
--   p_cart=>jsonb_build_array(jsonb_build_object(
--     'product',jsonb_build_object('id','<PRODUCT_ID>'),'quantity',1)),
--   p_total=>0,p_payment_method=>'tarjeta',p_location_id=>'<LOCATION_ID>',
--   p_order_type=>'retiro',p_idempotency_key=>'concurrent-b-<UUID>',
--   p_request_fingerprint=>'concurrent-b-fingerprint');
--
-- Then assert:
-- select stock >= 0 from public.inventory where product_id='<PRODUCT_ID>'
--   and location_id='<LOCATION_ID>';
--
-- Concurrent approval/cancellation test: create one online order and payment,
-- then run the approval call in Session A and cancel_order in Session B at the
-- same time. One row lock must serialize the outcome. Assert that the order
-- has exactly one terminal financial outcome, never both released stock and
-- an approved fulfillment state, and that no inventory row is negative.
--
-- Session A:
-- select public.approve_payment('<PAYMENT_ID>','concurrent-approval-reference',<AMOUNT>,now());
-- Session B:
-- select public.cancel_order('<ORDER_ID>');
--
-- Zero-total lifecycle test: use a staging promotion that produces a fully
-- discounted cart, call create_online_order with that promotion, do not create
-- a payment attempt, set reservation_expires_at into the past, then run:
-- select public.expire_order_reservations();
-- Assert payment_status='not_required', status='cancelled', and
-- reservation_status='released'. A zero-total order must never become paid.
--
-- Worker monitoring/retry checks:
-- select public.expire_order_reservations();
-- select count(*) from public.orders
--   where reservation_status='reserved' and reservation_expires_at<=now();
-- select count(*) from public.payment_events
--   where processing_status='needs_reconciliation';
