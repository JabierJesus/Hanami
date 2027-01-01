-- Disposable regression for approved reservations and terminal late approval.
begin;

do $test$
declare
  v_product_id text;
  v_location_id uuid := '10000000-0000-1000-8000-000000000001';
  before_stock integer;
  after_stock integer;
  approved_order uuid;
  late_order uuid;
  late_payment uuid;
  scheduler_count integer;
  commit_result boolean;
begin
  select p.id into strict v_product_id from public.products p order by p.id limit 1;
  select stock into strict before_stock from public.inventory
    where inventory.product_id=v_product_id and inventory.location_id=v_location_id;

  insert into public.orders(
    order_type,payment_method,total,subtotal,discount_total,status,
    location_id,order_channel,payment_status,payment_approved_at,reservation_status,reservation_expires_at
  ) values (
    'retiro','tarjeta',100,100,0,'pending',v_location_id,'online','approved',now(),'reserved',now()-interval '1 minute'
  ) returning id into approved_order;
  insert into public.order_items(order_id,product_id,product_name,quantity,unit_price)
  values(approved_order,v_product_id,'Lifecycle fixture',1,100);

  scheduler_count := public.expire_order_reservations();
  if scheduler_count <> 0 then raise exception 'Scheduler released an approved reservation'; end if;
  if (select reservation_status from public.orders where id=approved_order) <> 'reserved' then
    raise exception 'Approved reservation was not preserved';
  end if;

  update public.orders set reservation_expires_at=now()+interval '30 minutes' where id=approved_order;
  update public.orders set status='preparing' where id=approved_order;
  commit_result := public.commit_order_reservation(approved_order);
  if commit_result is not false then raise exception 'Repeated fulfillment commit was not idempotent'; end if;
  if (select reservation_status from public.orders where id=approved_order) <> 'committed' then
    raise exception 'Approved fulfillment did not commit reservation';
  end if;
  perform public.cancel_order(approved_order);
  if (select stock from public.inventory where inventory.product_id=v_product_id and inventory.location_id=v_location_id) <> before_stock then
    raise exception 'Approved cancellation incorrectly restored inventory';
  end if;

  insert into public.orders(
    order_type,payment_method,total,subtotal,discount_total,status,
    location_id,order_channel,payment_status,reservation_status,reservation_expires_at
  ) values (
    'retiro','tarjeta',100,100,0,'pending',v_location_id,'online','pending','reserved',now()-interval '1 minute'
  ) returning id into late_order;
  insert into public.order_items(order_id,product_id,product_name,quantity,unit_price)
  values(late_order,v_product_id,'Lifecycle fixture',1,100);
  update public.inventory set stock=stock-1 where inventory.product_id=v_product_id and inventory.location_id=v_location_id;
  insert into public.payments(order_id,attempt_number,idempotency_key,amount,status,created_at,expires_at)
  values(late_order,1,'phase3d-late-approval-key',100,'pending',now()-interval '2 minutes',now()-interval '1 minute')
  returning id into late_payment;

  perform public.approve_payment(late_payment,'phase3d-late-provider-ref',100,now());
  if (select status from public.orders where id=late_order) <> 'cancelled' then
    raise exception 'Late approval left the order pending';
  end if;
  if (select status from public.payments where id=late_payment) <> 'late_approved' then
    raise exception 'Late approval was not retained as reconciliation evidence';
  end if;
  if (select reservation_status from public.orders where id=late_order) <> 'released' then
    raise exception 'Late approval did not release the uncommitted reservation';
  end if;
  select stock into after_stock from public.inventory
    where inventory.product_id=v_product_id and inventory.location_id=v_location_id;
  if after_stock <> before_stock then
    raise exception 'Late approval did not restore the reserved stock exactly once';
  end if;
end
$test$;

rollback;
