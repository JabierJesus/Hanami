-- Hanami development cleanup: disposable test catalog and transactions
-- SINGLE-STATEMENT, ATOMIC PL/pgSQL VERSION
-- Review only. Codex has not executed this block.
--
-- Before executing, set the confirmation in the same Supabase SQL Editor
-- session, then execute this file:
--
--   set app.hanami_cleanup_confirmation =
--     'DELETE_ALL_AUTHORIZED_DEVELOPMENT_DATA';
--
-- The DO block itself is atomic. Any exception rolls back every DELETE.
-- Authorized scope: 52 orders, 62 order_items, 28 products, 5 promotions,
-- associated redemptions/relationships, 56 inventory rows and 60 movements.
-- Preserved: customers, privacy_requests, locations, admin_users, auth.users,
-- functions, security policies, extensions and configuration.
--
-- Current read-only MCP inspection found those disposable tables already empty
-- in the connected project. Therefore this script will correctly abort there
-- with a pre-delete count mismatch; it will not delete anything.

do $cleanup$
declare
  v_confirmation text;
  v_order_ids uuid[];
  v_product_ids text[];
  v_promotion_ids uuid[];

  v_orders bigint;
  v_order_items bigint;
  v_redemptions bigint;
  v_products bigint;
  v_promotions bigint;
  v_inventory bigint;
  v_inventory_movements bigint;
  v_customers bigint;
  v_privacy_requests bigint;
  v_locations bigint;
  v_admin_users bigint;
  v_auth_users bigint;
  v_functions bigint;
  v_policies bigint;
  v_delete_triggers bigint;

  v_after bigint;
begin
  -- Null-safe explicit confirmation check.
  v_confirmation := current_setting('app.hanami_cleanup_confirmation', true);
  if v_confirmation is distinct from 'DELETE_ALL_AUTHORIZED_DEVELOPMENT_DATA' then
    raise exception 'Cleanup disabled: explicit confirmation is required';
  end if;

  -- Prevent concurrent writes to both deletion targets and protected records.
  -- These are the tables inspected for FK/cascade and DELETE-trigger effects.
  lock table
    public.orders,
    public.order_items,
    public.promotion_redemptions,
    public.promotions,
    public.promotion_customers,
    public.promotion_products,
    public.promotion_groups,
    public.promotion_group_products,
    public.products,
    public.inventory,
    public.inventory_movements,
    public.categories,
    public.customers,
    public.privacy_requests,
    public.locations,
    public.admin_users,
    auth.users
  in share row exclusive mode;

  -- Capture exact baseline counts.
  select count(*) into v_orders from public.orders;
  select count(*) into v_order_items from public.order_items;
  select count(*) into v_redemptions from public.promotion_redemptions;
  select count(*) into v_products from public.products;
  select count(*) into v_promotions from public.promotions;
  select count(*) into v_inventory from public.inventory;
  select count(*) into v_inventory_movements from public.inventory_movements;
  select count(*) into v_customers from public.customers;
  select count(*) into v_privacy_requests from public.privacy_requests;
  select count(*) into v_locations from public.locations;
  select count(*) into v_admin_users from public.admin_users;
  select count(*) into v_auth_users from auth.users;
  select count(*) into v_functions from pg_proc
    where pronamespace not in ('pg_catalog'::regnamespace,
                               'information_schema'::regnamespace);
  select count(*) into v_policies from pg_policies;

  -- Inspect non-internal DELETE triggers. The live inspection found none.
  select count(*) into v_delete_triggers
  from pg_trigger t
  join pg_class c on c.oid=t.tgrelid
  join pg_namespace n on n.oid=c.relnamespace
  where not t.tgisinternal
    and n.nspname='public'
    and c.relname in (
      'orders','order_items','promotion_redemptions','promotions',
      'promotion_customers','promotion_products','promotion_groups',
      'promotion_group_products','products','inventory','inventory_movements'
    )
    and (t.tgtype & 8) <> 0;

  if v_delete_triggers <> 0 then
    raise exception
      'Aborted: unexpected user DELETE triggers found on cleanup tables: %',
      v_delete_triggers;
  end if;

  -- Exact authorized scope. Any drift aborts before a DELETE.
  if v_orders <> 52
     or v_order_items <> 62
     or v_redemptions <> 5
     or v_products <> 28
     or v_promotions <> 5
     or v_inventory <> 56
     or v_inventory_movements <> 60
     or v_customers <> 43
     or v_locations <> 2
     or v_admin_users <> 1 then
    raise exception
      'Pre-delete count mismatch: orders %, items %, redemptions %, products %, promotions %, inventory %, movements %, customers %, locations %, admins %',
      v_orders, v_order_items, v_redemptions, v_products, v_promotions,
      v_inventory, v_inventory_movements, v_customers, v_locations,
      v_admin_users;
  end if;

  -- Store the authorized IDs in typed local arrays.
  select coalesce(array_agg(id order by id), '{}'::uuid[])
    into v_order_ids from public.orders;
  select coalesce(array_agg(id order by id), '{}'::text[])
    into v_product_ids from public.products;
  select coalesce(array_agg(id order by id), '{}'::uuid[])
    into v_promotion_ids from public.promotions;

  if coalesce(array_length(v_order_ids, 1), 0) <> 52
     or coalesce(array_length(v_product_ids, 1), 0) <> 28
     or coalesce(array_length(v_promotion_ids, 1), 0) <> 5 then
    raise exception 'Authorized ID array population mismatch';
  end if;

  -- Validate that all order-linked promotions are within the authorized scope.
  if exists (
    select 1
    from public.orders o
    where o.promotion_id is not null
      and not (o.promotion_id = any(v_promotion_ids))
  ) then
    raise exception 'Order references a promotion outside the authorized scope';
  end if;

  raise notice
    'Pre-delete validation passed: orders=%, items=%, redemptions=%, products=%, promotions=%, inventory=%, movements=%',
    v_orders, v_order_items, v_redemptions, v_products, v_promotions,
    v_inventory, v_inventory_movements;

  -- FK-safe deletion order.
  delete from public.promotion_redemptions
  where order_id = any(v_order_ids)
     or promotion_id = any(v_promotion_ids);

  delete from public.order_items
  where order_id = any(v_order_ids);

  delete from public.orders
  where id = any(v_order_ids);

  delete from public.promotion_customers
  where promotion_id = any(v_promotion_ids);

  delete from public.promotion_products
  where promotion_id = any(v_promotion_ids)
     or product_id = any(v_product_ids);

  delete from public.promotion_group_products
  where group_id in (
          select id from public.promotion_groups
          where promotion_id = any(v_promotion_ids)
        )
     or product_id = any(v_product_ids);

  delete from public.promotion_groups
  where promotion_id = any(v_promotion_ids);

  delete from public.promotions
  where id = any(v_promotion_ids);

  delete from public.inventory_movements
  where product_id = any(v_product_ids);

  delete from public.inventory
  where product_id = any(v_product_ids);

  delete from public.products
  where id = any(v_product_ids);

  -- Exact post-delete validation.
  select count(*) into v_after from public.orders;
  if v_after <> 0 then raise exception 'Orders remain after cleanup: %', v_after; end if;

  select count(*) into v_after from public.order_items;
  if v_after <> 0 then raise exception 'Order items remain after cleanup: %', v_after; end if;

  select count(*) into v_after from public.promotion_redemptions;
  if v_after <> 0 then raise exception 'Redemptions remain after cleanup: %', v_after; end if;

  select count(*) into v_after from public.products;
  if v_after <> 0 then raise exception 'Products remain after cleanup: %', v_after; end if;

  select count(*) into v_after from public.promotions;
  if v_after <> 0 then raise exception 'Promotions remain after cleanup: %', v_after; end if;

  select count(*) into v_after from public.inventory;
  if v_after <> 0 then raise exception 'Inventory rows remain after cleanup: %', v_after; end if;

  select count(*) into v_after from public.inventory_movements;
  if v_after <> 0 then raise exception 'Inventory movements remain after cleanup: %', v_after; end if;

  select count(*) into v_after from public.promotion_customers;
  if v_after <> 0 then raise exception 'Promotion customer rows remain: %', v_after; end if;

  select count(*) into v_after from public.promotion_products;
  if v_after <> 0 then raise exception 'Promotion product rows remain: %', v_after; end if;

  select count(*) into v_after from public.promotion_groups;
  if v_after <> 0 then raise exception 'Promotion groups remain: %', v_after; end if;

  select count(*) into v_after from public.promotion_group_products;
  if v_after <> 0 then raise exception 'Promotion group product rows remain: %', v_after; end if;

  if (select count(*) from public.customers) <> v_customers then
    raise exception 'Customer count changed';
  end if;
  if (select count(*) from public.privacy_requests) <> v_privacy_requests then
    raise exception 'Privacy request count changed';
  end if;
  if (select count(*) from public.locations) <> v_locations then
    raise exception 'Location count changed';
  end if;
  if (select count(*) from public.admin_users) <> v_admin_users then
    raise exception 'Admin user count changed';
  end if;
  if (select count(*) from auth.users) <> v_auth_users then
    raise exception 'Auth user count changed';
  end if;
  if (select count(*) from pg_proc
      where pronamespace not in ('pg_catalog'::regnamespace,
                                 'information_schema'::regnamespace))
      <> v_functions then
    raise exception 'Function count changed';
  end if;
  if (select count(*) from pg_policies) <> v_policies then
    raise exception 'Security policy count changed';
  end if;

  raise notice
    'Cleanup committed successfully. Preserved customers=%, privacy_requests=%, locations=%, admin_users=%, auth_users=%, functions=%, policies=%',
    v_customers, v_privacy_requests, v_locations, v_admin_users,
    v_auth_users, v_functions, v_policies;
end
$cleanup$;
