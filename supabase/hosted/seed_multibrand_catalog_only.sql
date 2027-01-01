-- Hosted staging synthetic multi-brand catalog extension.
-- Additive only: does not update or delete locations, products, inventory,
-- reservations, customers, orders, payments or financial records.

begin;

do $fixture_preflight$
begin
  if to_regclass('public.product_brand_visibility') is null then
    raise exception 'Phase 3D migration must be applied first';
  end if;
end
$fixture_preflight$;

insert into public.categories(id, name, active)
values
  ('20000000-0000-0000-0000-000000000003', 'Staging Onigiri', true),
  ('20000000-0000-0000-0000-000000000004', 'Staging Mote con Huesillo', true)
on conflict (id) do nothing;

insert into public.products(id, name, category_id, price, image, active)
values
  ('staging-onigiri-001', 'Onigiri staging', '20000000-0000-0000-0000-000000000003', 2000, null, true),
  ('staging-mote-001', 'Mote con huesillo staging', '20000000-0000-0000-0000-000000000004', 1800, null, true)
on conflict (id) do nothing;

-- Existing mochi and taiyaki inventory is untouched. These rows only add
-- stock for the new synthetic product records.
insert into public.inventory(product_id, location_id, stock, active)
values
  ('staging-onigiri-001', '10000000-0000-1000-8000-000000000001', 12, true),
  ('staging-onigiri-001', '10000000-0000-1000-8000-000000000002', 9, true),
  ('staging-mote-001', '10000000-0000-1000-8000-000000000002', 15, true)
on conflict (product_id, location_id) do nothing;

-- Storefront visibility is independent from physical availability. Onigiri
-- is physically stocked at Mirador for POS, but is initially web-visible only
-- on Hanami. Mochi remains shared across both storefronts.
insert into public.product_brand_visibility(product_id, brand_id)
values
  ('staging-onigiri-001', 'hanami'),
  ('staging-mote-001', 'mirador')
on conflict do nothing;

commit;
