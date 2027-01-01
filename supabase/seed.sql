-- Hanami synthetic local-only fixtures.
--
-- Run only after a reviewed public schema baseline has been imported locally.
-- This file contains no real customer data, Auth records, remote IDs, or
-- credentials, and does not execute the Phase 1 payment migration.

begin;

do $fixture_preflight$
begin
  if to_regclass('public.locations') is null
     or to_regclass('public.categories') is null
     or to_regclass('public.products') is null
     or to_regclass('public.inventory') is null
     or to_regclass('public.customers') is null
     or to_regclass('public.promotions') is null
     or to_regclass('public.admin_users') is null then
    raise exception 'Reviewed Hanami public schema baseline is required before seed.sql';
  end if;
end
$fixture_preflight$;

insert into public.locations(id,name,active)
values
  ('10000000-0000-1000-8000-000000000001','Staging Centro',true),
  ('10000000-0000-1000-8000-000000000002','Staging Norte',true)
on conflict (id) do update set name=excluded.name,active=excluded.active;

insert into public.categories(id,name,active)
values
  ('20000000-0000-0000-0000-000000000001','Staging Mochi',true),
  ('20000000-0000-0000-0000-000000000002','Staging Taiyaki',true)
on conflict (id) do update set name=excluded.name,active=excluded.active;

insert into public.products(id,name,category_id,price,image,active)
values
  ('staging-mochi-001','Mochi staging','20000000-0000-0000-0000-000000000001',1500,null,true),
  ('staging-taiyaki-001','Taiyaki staging','20000000-0000-0000-0000-000000000002',2200,null,true)
on conflict (id) do update set
  name=excluded.name,category_id=excluded.category_id,price=excluded.price,
  image=excluded.image,active=excluded.active;

insert into public.inventory(product_id,location_id,stock,active)
select p.id,l.id,20,true
from public.products p cross join public.locations l
where p.id in ('staging-mochi-001','staging-taiyaki-001')
on conflict (product_id,location_id) do update
set stock=excluded.stock,active=excluded.active;

insert into public.customers(
  id,name,phone,email,birthday,marketing_consent,marketing_consent_at,hanami_id)
values
  ('30000000-0000-0000-0000-000000000001','Cliente staging 1','+56900000001','customer1@hanami.test',null,false,null,'HN-STAGE01'),
  ('30000000-0000-0000-0000-000000000002','Cliente staging 2','+56900000002','customer2@hanami.test',null,false,null,'HN-STAGE02')
on conflict (id) do update set
  name=excluded.name,phone=excluded.phone,email=excluded.email,
  birthday=excluded.birthday,marketing_consent=excluded.marketing_consent,
  marketing_consent_at=excluded.marketing_consent_at,hanami_id=excluded.hanami_id;

insert into public.promotions(
  id,code,name,type,discount_value,minimum_purchase,max_discount,
  starts_at,expires_at,usage_limit,one_per_customer,automatic,active,
  buy_quantity,free_quantity,location_id,channel,description,usage_count)
values
  ('40000000-0000-0000-0000-000000000001','STAGING10','Staging ten percent',
   'percentage',10,0,null,now()-interval '1 day',now()+interval '30 days',
   100,false,false,true,null,null,null,'online','Synthetic staging promotion',0)
on conflict (id) do update set
  code=excluded.code,name=excluded.name,type=excluded.type,
  discount_value=excluded.discount_value,minimum_purchase=excluded.minimum_purchase,
  max_discount=excluded.max_discount,starts_at=excluded.starts_at,
  expires_at=excluded.expires_at,usage_limit=excluded.usage_limit,
  one_per_customer=excluded.one_per_customer,automatic=excluded.automatic,
  active=excluded.active,channel=excluded.channel,
  description=excluded.description,usage_count=excluded.usage_count;

insert into public.promotion_products(promotion_id,product_id)
values
  ('40000000-0000-0000-0000-000000000001','staging-mochi-001'),
  ('40000000-0000-0000-0000-000000000001','staging-taiyaki-001')
on conflict do nothing;

-- Role rows are created only for explicitly created local Auth users. This
-- never inserts into auth.users.
insert into public.admin_users(user_id,role,active)
select id,case email
  when 'admin@hanami.test' then 'admin'
  when 'pos@hanami.test' then 'pos'
end,true
from auth.users
where email in ('admin@hanami.test','pos@hanami.test')
on conflict (user_id) do update set role=excluded.role,active=excluded.active;

commit;
