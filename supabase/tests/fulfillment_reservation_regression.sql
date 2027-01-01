-- Local-only regression test. It runs in one transaction and rolls back all
-- synthetic rows. It must not be run against production.
begin;

do $test$
declare
  fixture_order_id uuid;
  fixture_product_id text;
  before_stock integer;
  after_stock integer;
  fixture_reservation_status text;
begin
  select id::text into fixture_product_id
  from public.products
  order by id
  limit 1;

  if fixture_product_id is null then
    raise exception 'No product fixture available';
  end if;

  select stock into before_stock
  from public.inventory
  where product_id=fixture_product_id
    and location_id='10000000-0000-1000-8000-000000000001'
  for update;

  if before_stock is null then
    raise exception 'No inventory fixture available';
  end if;

  insert into public.orders(
    order_type,payment_method,total,subtotal,discount_total,status,
    location_id,order_channel,payment_status,payment_approved_at,reservation_status,
    reservation_expires_at
  ) values (
    'retiro','tarjeta',100,100,0,'pending',
    '10000000-0000-1000-8000-000000000001','online','approved',now(),'reserved',
    now()-interval '1 minute'
  ) returning id into fixture_order_id;

  insert into public.order_items(
    order_id,product_id,product_name,quantity,unit_price
  )
  select fixture_order_id,p.id::text,p.name,1,p.price
  from public.products p
  where p.id=fixture_product_id;

  update public.orders
  set status='preparing'
  where id=fixture_order_id;

  select reservation_status into fixture_reservation_status
  from public.orders
  where id=fixture_order_id;

  if fixture_reservation_status <> 'committed' then
    raise exception 'Approved expired reservation was not committed';
  end if;

  select stock into after_stock
  from public.inventory
  where product_id=fixture_product_id
    and location_id='10000000-0000-1000-8000-000000000001';

  if after_stock <> before_stock then
    raise exception 'Fulfillment transition deducted inventory unexpectedly';
  end if;
end
$test$;

rollback;
