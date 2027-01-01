-- Phase 3D disposable-database regression checks.
do $$
begin
  if to_regclass('public.product_brand_visibility') is null then
    raise exception 'product_brand_visibility was not created';
  end if;
  if not has_table_privilege('service_role', 'public.product_brand_visibility', 'select') then
    raise exception 'service_role cannot read product_brand_visibility';
  end if;
  if not exists (
    select 1 from public.product_brand_visibility where brand_id = 'hanami'
  ) then
    raise exception 'Hanami visibility seed is empty';
  end if;
  if exists (
    select 1 from public.orders where order_channel = 'online' and storefront_brand is distinct from 'hanami'
  ) then
    raise exception 'Existing online order attribution is invalid';
  end if;
  if exists (
    select 1 from public.orders
    where order_channel = 'pos' and storefront_brand is not null
  ) then
    raise exception 'POS orders must not infer a storefront brand';
  end if;
  if not has_function_privilege(
    'service_role',
    'public.create_online_order_for_brand(jsonb,integer,text,uuid,uuid,text,text,text,text,text,text,timestamptz)',
    'execute'
  ) then
    raise exception 'service_role cannot execute brand-aware online order function';
  end if;
end
$$;

select 'phase3d_multibrand checks passed' as result;
