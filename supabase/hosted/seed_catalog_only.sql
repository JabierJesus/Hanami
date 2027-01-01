-- Hosted staging synthetic catalog only.
-- Idempotent and limited to locations, categories, products and inventory.
-- Does not create Auth users, customers, promotions, orders or payments.

begin;

do $fixture_preflight$
begin
  if to_regclass('public.locations') is null
     or to_regclass('public.categories') is null
     or to_regclass('public.products') is null
     or to_regclass('public.inventory') is null then
    raise exception 'Hanami catalog schema is required before seed_catalog_only.sql';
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

commit;
