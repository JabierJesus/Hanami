-- Phase 3D: shared catalog visibility and online storefront attribution.
-- Validate against a disposable database before applying to an authorized
-- environment. The hosted staging ledger records this migration as applied;
-- the original Hanami project remains out of scope.

begin;

create table if not exists public.product_brand_visibility (
  product_id text not null references public.products(id) on delete cascade,
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  created_at timestamptz not null default now(),
  primary key (product_id, brand_id)
);

create index if not exists product_brand_visibility_brand_idx
  on public.product_brand_visibility(brand_id, product_id);

alter table public.product_brand_visibility enable row level security;
revoke all on public.product_brand_visibility from public, anon, authenticated;
grant select on public.product_brand_visibility to service_role;

-- Existing products remain visible on Hanami. Mirador starts with Mote con
-- Huesillo products and mochis; physical inventory remains location-specific.
insert into public.product_brand_visibility(product_id, brand_id)
select p.id, 'hanami' from public.products p
on conflict do nothing;

insert into public.product_brand_visibility(product_id, brand_id)
select p.id, 'mirador'
from public.products p
where lower(p.name) like '%mote%'
   or lower(p.name) like '%huesillo%'
   or lower(p.name) like '%mochi%'
on conflict do nothing;

alter table public.orders
  add column if not exists storefront_brand text;

update public.orders
set storefront_brand = case when order_channel = 'online' then 'hanami' else null end
where storefront_brand is null;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.orders'::regclass
      and conname = 'orders_storefront_brand_check'
  ) then
    alter table public.orders
      add constraint orders_storefront_brand_check
      check (storefront_brand is null or storefront_brand in ('hanami', 'mirador'));
  end if;
end
$$;

create or replace function public.set_default_storefront_brand()
returns trigger
language plpgsql
set search_path=public,pg_catalog
as $function$
begin
  if new.order_channel = 'pos' then
    new.storefront_brand := null;
  elsif new.order_channel = 'online' and new.storefront_brand is null then
    new.storefront_brand := 'hanami';
  end if;
  return new;
end
$function$;

drop trigger if exists orders_default_storefront_brand on public.orders;
create trigger orders_default_storefront_brand
before insert or update of order_channel, storefront_brand on public.orders
for each row execute function public.set_default_storefront_brand();

create or replace function public.create_online_order_for_brand(
  p_cart jsonb,
  p_total integer,
  p_payment_method text,
  p_location_id uuid,
  p_customer_id uuid default null,
  p_order_type text default 'retiro',
  p_order_time text default null,
  p_promotion_code text default null,
  p_idempotency_key text default null,
  p_request_fingerprint text default null,
  p_storefront_brand text default 'hanami',
  p_reservation_expires_at timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  item jsonb;
  product_id_value text;
  result jsonb;
begin
  if p_storefront_brand not in ('hanami', 'mirador') then
    raise exception 'Invalid storefront brand';
  end if;

  for item in select * from jsonb_array_elements(p_cart) loop
    product_id_value := item->'product'->>'id';
    if not exists (
      select 1 from public.product_brand_visibility v
      where v.product_id = product_id_value
        and v.brand_id = p_storefront_brand
    ) then
      raise exception 'Product is not available on this storefront';
    end if;
  end loop;

  result := public.create_online_order(
    p_cart, p_total, p_payment_method, p_location_id, p_customer_id,
    p_order_type, p_order_time, p_promotion_code, p_idempotency_key,
    p_request_fingerprint, p_reservation_expires_at
  );

  update public.orders
  set storefront_brand = p_storefront_brand
  where id = (result->>'orderId')::uuid;

  return result;
end
$function$;

revoke all on function public.create_online_order_for_brand(
  jsonb, integer, text, uuid, uuid, text, text, text, text, text, text, timestamptz
) from public, anon, authenticated;
grant execute on function public.create_online_order_for_brand(
  jsonb, integer, text, uuid, uuid, text, text, text, text, text, text, timestamptz
) to service_role;

commit;
