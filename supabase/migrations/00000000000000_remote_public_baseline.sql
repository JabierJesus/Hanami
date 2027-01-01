


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "public"."adjust_inventory"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_stock integer;
  v_new_stock integer;
begin
  if p_quantity_change = 0 then
    raise exception 'El cambio de inventario no puede ser 0';
  end if;

  if trim(p_reason) = '' then
    raise exception 'El motivo es obligatorio';
  end if;

  select stock
  into v_stock
  from inventory
  where product_id = p_product_id
    and location_id = p_location_id
    and active = true
  for update;

  if not found then
    raise exception 'No existe inventario activo para este producto y local';
  end if;

  v_new_stock := v_stock + p_quantity_change;

  if v_new_stock < 0 then
    raise exception 'El stock no puede quedar negativo';
  end if;

  update inventory
  set
    stock = v_new_stock,
    updated_at = now()
  where product_id = p_product_id
    and location_id = p_location_id;

  perform record_inventory_movement(
    p_product_id,
    p_location_id,
    p_quantity_change,
    p_reason
  );

  return v_new_stock;
end;
$$;


ALTER FUNCTION "public"."adjust_inventory"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."apply_promotion"("p_code" "text", "p_cart" "jsonb", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text" DEFAULT 'online'::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_validation jsonb;
  v_promotion promotions%rowtype;

  v_promotion_id uuid;
  v_type text;

  v_subtotal integer := 0;
  v_discount integer := 0;

  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_price integer;
begin

  /*
    Find the promotion.

    Code supplied:
      find that specific promotion.

    No code:
      find an active automatic promotion.
  */

  if p_code is not null
     and trim(p_code) <> '' then

    v_validation := validate_promotion(
      p_code,
      p_customer_id,
      p_location_id,
      p_channel
    );

    if not (v_validation->>'valid')::boolean then
      return v_validation;
    end if;

    v_promotion_id :=
      (v_validation->'promotion'->>'id')::uuid;

  else

    select *
    into v_promotion
    from promotions
    where active = true
      and automatic = true
      and (starts_at is null or now() >= starts_at)
      and (expires_at is null or now() <= expires_at)
      and (
        channel = 'both'
        or channel = p_channel
      )
      and (
        location_id is null
        or location_id = p_location_id
      )
    order by created_at asc
    limit 1;

    if not found then
      return jsonb_build_object(
        'valid', false,
        'error',
        'No hay promociones automáticas disponibles.'
      );
    end if;

    v_promotion_id := v_promotion.id;

  end if;

  /*
    Load the promotion.
  */

  select *
  into v_promotion
  from promotions
  where id = v_promotion_id;

  if not found then
    return jsonb_build_object(
      'valid', false,
      'error',
      'Promoción no encontrada.'
    );
  end if;

  v_type := v_promotion.type;

  /*
    Calculate the real cart subtotal
    using database prices.
  */

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id :=
      v_item->'product'->>'id';

    v_quantity :=
      (v_item->>'quantity')::integer;

    if v_quantity is null
       or v_quantity <= 0 then
      raise exception 'Cantidad inválida';
    end if;

    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;

    if not found then
      raise exception
        'Producto % no existe o no está activo',
        v_product_id;
    end if;

    v_subtotal :=
      v_subtotal + (v_price * v_quantity);

  end loop;

  /*
    Minimum purchase.
  */

  if v_subtotal <
     coalesce(
       v_promotion.minimum_purchase,
       0
     ) then

    return jsonb_build_object(
      'valid', false,
      'error',
      'El pedido no alcanza el mínimo requerido para esta promoción.',
      'subtotal',
      v_subtotal
    );

  end if;

  /*
    Calculate discount according to promotion type.
  */

  if v_type = 'percentage'
     or v_type = 'fixed' then

    v_discount :=
      calculate_promotion_discount(
        v_promotion_id,
        v_subtotal
      );

  elsif v_type in (
    '2x1',
    '3x2',
    'quantity'
  ) then

    v_discount :=
      calculate_quantity_discount(
        v_promotion_id,
        p_cart
      );

  elsif v_type = 'combo' then

    v_discount :=
      calculate_combo_discount(
        v_promotion_id,
        p_cart
      );

  else

    return jsonb_build_object(
      'valid', false,
      'error',
      'Tipo de promoción no soportado.'
    );

  end if;

  /*
    A promotion that doesn't actually
    apply to the cart is invalid.
  */

  if v_discount <= 0 then

    return jsonb_build_object(
      'valid', false,
      'error',
      'El pedido no cumple las condiciones de esta promoción.'
    );

  end if;

  /*
    Return the calculated promotion.
  */

  return jsonb_build_object(
    'valid', true,

    'promotion',
    jsonb_build_object(
      'id', v_promotion.id,
      'code', v_promotion.code,
      'name', v_promotion.name,
      'type', v_promotion.type,
      'discountValue',
      v_promotion.discount_value,
      'minimumPurchase',
      v_promotion.minimum_purchase,
      'maxDiscount',
      v_promotion.max_discount,
      'comboPrice',
      v_promotion.combo_price
    ),

    'subtotal',
    v_subtotal,

    'discount',
    v_discount,

    'total',
    greatest(
      v_subtotal - v_discount,
      0
    )
  );

end;
$$;


ALTER FUNCTION "public"."apply_promotion"("p_code" "text", "p_cart" "jsonb", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_3x2_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_promotion promotions%rowtype;
  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_price integer;

  v_eligible_quantity integer := 0;
  v_free_quantity integer := 0;
  v_discount integer := 0;

  v_prices integer[];
  v_index integer;
begin

  select *
  into v_promotion
  from promotions
  where id = p_promotion_id;

  if not found then
    raise exception 'Promoción no encontrada';
  end if;

  if v_promotion.type <> '3x2' then
    raise exception 'La promoción no es de tipo 3x2';
  end if;

  for v_item in
    select * from jsonb_array_elements(p_cart)
  loop

    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;

    if v_quantity is null or v_quantity <= 0 then
      continue;
    end if;

    /*
      Get the real price from the database.
      We deliberately ignore any price sent by the client.
    */

    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;

    if not found then
      raise exception
        'Producto % no existe o no está activo',
        v_product_id;
    end if;

    if exists (
      select 1
      from promotion_products
      where promotion_id = p_promotion_id
        and product_id = v_product_id
    ) then

      for v_index in 1..v_quantity loop
        v_prices := array_append(
          v_prices,
          v_price
        );
      end loop;

      v_eligible_quantity :=
        v_eligible_quantity + v_quantity;

    end if;

  end loop;

  if v_eligible_quantity < 3 then
    return 0;
  end if;

  v_free_quantity :=
    floor(v_eligible_quantity / 3.0);

  select coalesce(sum(price), 0)
  into v_discount
  from (
    select unnest(v_prices) as price
    order by price
    limit v_free_quantity
  ) prices;

  return v_discount;

end;
$$;


ALTER FUNCTION "public"."calculate_3x2_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_combo_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_promotion promotions%rowtype;

  v_group record;
  v_item jsonb;

  v_product_id text;
  v_quantity integer;
  v_price integer;

  v_group_quantity integer;
  v_combo_count integer := null;

  v_combo_price integer;
  v_discount integer := 0;
  v_combo_normal_price integer;

  v_group_prices jsonb;
  v_price_list jsonb;

  v_index integer;
  v_group_index integer;
begin

  /*
    Load promotion.
  */

  select *
  into v_promotion
  from promotions
  where id = p_promotion_id;

  if not found then
    raise exception 'Promoción no encontrada';
  end if;

  /*
    Validate combo price.
  */

  if v_promotion.combo_price is null
     or v_promotion.combo_price < 0 then
    raise exception
      'La promoción no tiene un precio de combo válido';
  end if;

  v_combo_price := v_promotion.combo_price;

  /*
    A combo needs at least two groups.
  */

  select count(*)
  into v_group_index
  from promotion_groups
  where promotion_id = p_promotion_id;

  if v_group_index < 2 then
    raise exception
      'Una promoción combo necesita al menos dos grupos';
  end if;

  /*
    Store the prices of each group as JSON.
  */

  create temp table combo_calculation_groups (
    group_order integer,
    prices jsonb
  ) on commit drop;

  /*
    Build one price list for every group.
  */

  for v_group in
    select
      id,
      group_order
    from promotion_groups
    where promotion_id = p_promotion_id
    order by group_order, created_at
  loop

    v_price_list := '[]'::jsonb;

    for v_item in
      select *
      from jsonb_array_elements(p_cart)
    loop

      v_product_id :=
        v_item->'product'->>'id';

      v_quantity :=
        (v_item->>'quantity')::integer;

      if v_quantity is null or v_quantity <= 0 then
        continue;
      end if;

      /*
        Check whether this product belongs
        to the current promotion group.
      */

      if exists (
        select 1
        from promotion_group_products
        where group_id = v_group.id
          and product_id = v_product_id
      ) then

        select price
        into v_price
        from products
        where id = v_product_id
          and active = true;

        if not found then
          raise exception
            'Producto % no existe o no está activo',
            v_product_id;
        end if;

        for v_index in 1..v_quantity loop

          v_price_list :=
            v_price_list || to_jsonb(v_price);

        end loop;

      end if;

    end loop;

    v_group_quantity :=
      jsonb_array_length(v_price_list);

    /*
      If any group has zero eligible items,
      no combo can be formed.
    */

    if v_group_quantity = 0 then
      return 0;
    end if;

    /*
      The smallest group determines
      how many complete combos exist.
    */

    if v_combo_count is null
       or v_group_quantity < v_combo_count then

      v_combo_count := v_group_quantity;

    end if;

    insert into combo_calculation_groups (
      group_order,
      prices
    )
    values (
      v_group.group_order,
      v_price_list
    );

  end loop;

  if v_combo_count is null
     or v_combo_count <= 0 then
    return 0;
  end if;

  /*
    For each combo, take the most expensive
    remaining item from every group.

    This prevents the customer from manipulating
    the cart to receive an unintended discount.
  */

  for v_index in 1..v_combo_count loop

    v_combo_normal_price := 0;

    for v_group in
      select
        group_order,
        prices
      from combo_calculation_groups
      order by group_order
    loop

      select
        (value)::integer
      into v_price
      from jsonb_array_elements(v_group.prices) with ordinality
      where ordinality = (
        select count(*)
        from jsonb_array_elements(v_group.prices)
      ) - v_index + 1;

      /*
        If the selected item doesn't exist,
        the combo cannot be formed.
      */

      if v_price is null then
        return 0;
      end if;

      v_combo_normal_price :=
        v_combo_normal_price + v_price;

    end loop;

    v_discount :=
      v_discount
      + greatest(
          v_combo_normal_price - v_combo_price,
          0
        );

  end loop;

  /*
    Respect maximum discount if configured.
  */

  if v_promotion.max_discount is not null then
    v_discount :=
      least(
        v_discount,
        v_promotion.max_discount
      );
  end if;

  return greatest(v_discount, 0);

end;
$$;


ALTER FUNCTION "public"."calculate_combo_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_promotion_discount"("p_promotion_id" "uuid", "p_subtotal" integer) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_promotion promotions%rowtype;
  v_discount integer := 0;
begin

  if p_subtotal is null or p_subtotal < 0 then
    raise exception 'Subtotal inválido';
  end if;

  select *
  into v_promotion
  from promotions
  where id = p_promotion_id;

  if not found then
    raise exception 'Promoción no encontrada';
  end if;

  if p_subtotal < coalesce(v_promotion.minimum_purchase, 0) then
    return 0;
  end if;

  if v_promotion.type = 'percentage' then

    v_discount := floor(
      p_subtotal * v_promotion.discount_value / 100.0
    );

  elsif v_promotion.type = 'fixed' then

    v_discount := v_promotion.discount_value;

  else

    return 0;

  end if;

  if v_promotion.max_discount is not null then
    v_discount := least(
      v_discount,
      v_promotion.max_discount
    );
  end if;

  v_discount := least(
    v_discount,
    p_subtotal
  );

  return v_discount;

end;
$$;


ALTER FUNCTION "public"."calculate_promotion_discount"("p_promotion_id" "uuid", "p_subtotal" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_quantity_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_promotion promotions%rowtype;

  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_price integer;

  v_eligible_quantity integer := 0;
  v_free_quantity integer := 0;
  v_discount integer := 0;

  v_prices integer[];
  v_quantity_counter integer;
begin

  select *
  into v_promotion
  from promotions
  where id = p_promotion_id;

  if not found then
    raise exception 'Promoción no encontrada';
  end if;

  if v_promotion.buy_quantity is null
     or v_promotion.free_quantity is null
     or v_promotion.buy_quantity <= 0
     or v_promotion.free_quantity <= 0 then

    raise exception
      'La promoción no tiene una configuración de cantidad válida';
  end if;

  if v_promotion.free_quantity >= v_promotion.buy_quantity then
    raise exception
      'La cantidad gratis debe ser menor que la cantidad de compra';
  end if;

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id :=
      v_item->'product'->>'id';

    v_quantity :=
      (v_item->>'quantity')::integer;

    if v_quantity is null or v_quantity <= 0 then
      continue;
    end if;

    if exists (
      select 1
      from promotion_products
      where promotion_id = p_promotion_id
        and product_id = v_product_id
    ) then

      select price
      into v_price
      from products
      where id = v_product_id
        and active = true;

      if not found then
        raise exception
          'Producto % no existe o no está activo',
          v_product_id;
      end if;

      for v_quantity_counter in 1..v_quantity loop
        v_prices := array_append(
          v_prices,
          v_price
        );
      end loop;

      v_eligible_quantity :=
        v_eligible_quantity + v_quantity;

    end if;

  end loop;

  if v_eligible_quantity < v_promotion.buy_quantity then
    return 0;
  end if;

  v_free_quantity :=
    floor(
      v_eligible_quantity::numeric
      / v_promotion.buy_quantity
    )
    * v_promotion.free_quantity;

  select coalesce(sum(price), 0)
  into v_discount
  from (
    select unnest(v_prices) as price
    order by price
    limit v_free_quantity
  ) prices;

  return v_discount;

end;
$$;


ALTER FUNCTION "public"."calculate_quantity_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cancel_order"("p_order_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_order orders%rowtype;
  v_item record;
  v_inventory_stock integer;
  v_promotion_id uuid;
  v_redemption_count integer;
begin

  /*
    ============================================================
    1. LOCK ORDER
       Prevent two cancellation requests from processing
       the same order at the same time.
    ============================================================
  */

  select *
  into v_order
  from orders
  where id = p_order_id
  for update;

  if not found then
    raise exception 'Pedido no encontrado';
  end if;


  /*
    ============================================================
    2. VALIDATE ORDER STATUS
    ============================================================
  */

  if v_order.status = 'cancelled' then
    raise exception 'El pedido ya está cancelado';
  end if;

  if v_order.status not in (
    'pending',
    'preparing',
    'ready',
    'completed'
  ) then
    raise exception
      'El pedido no puede ser cancelado desde su estado actual';
  end if;


  /*
    ============================================================
    3. RESTORE INVENTORY
       Lock each inventory row before changing it.
    ============================================================
  */

  for v_item in
    select
      product_id,
      quantity
    from order_items
    where order_id = p_order_id
  loop

    select stock
    into v_inventory_stock
    from inventory
    where product_id = v_item.product_id
      and location_id = v_order.location_id
    for update;

    if not found then
      raise exception
        'No existe inventario para el producto % en este local',
        v_item.product_id;
    end if;

    update inventory
    set
      stock = v_inventory_stock + v_item.quantity,
      updated_at = now()
    where product_id = v_item.product_id
      and location_id = v_order.location_id;


    /*
      Audit trail.
    */

    insert into inventory_movements (
      product_id,
      location_id,
      quantity_change,
      reason
    )
    values (
      v_item.product_id,
      v_order.location_id,
      v_item.quantity,
      'Pedido cancelado'
    );

  end loop;


  /*
    ============================================================
    4. RESTORE PROMOTION USAGE
       If this order consumed a promotion redemption,
       undo that redemption and return the usage slot.
    ============================================================
  */

  v_promotion_id := v_order.promotion_id;

  if v_promotion_id is not null then

    /*
      Remove the redemption belonging specifically
      to this order.
    */

    delete from promotion_redemptions
    where order_id = p_order_id
      and promotion_id = v_promotion_id;

    get diagnostics v_redemption_count = row_count;


    /*
      Only decrease usage_count if a redemption actually
      existed for this order.
    */

    if v_redemption_count > 0 then

      update promotions
      set usage_count = greatest(usage_count - 1, 0)
      where id = v_promotion_id;

    end if;

  end if;


  /*
    ============================================================
    5. MARK ORDER AS CANCELLED
       This happens only after all previous operations succeed.
    ============================================================
  */

  update orders
  set status = 'cancelled'
  where id = p_order_id;


  /*
    ============================================================
    6. RETURN
    ============================================================
  */

  return jsonb_build_object(
    'success', true,
    'status', 'cancelled'
  );

end;
$$;


ALTER FUNCTION "public"."cancel_order"("p_order_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_online_order"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid" DEFAULT NULL::"uuid", "p_order_type" "text" DEFAULT 'retiro'::"text", "p_order_time" "text" DEFAULT NULL::"text", "p_promotion_code" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$

declare
  v_order_id uuid;
  v_order_number bigint;

  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_name text;
  v_price integer;
  v_option text;

  v_stock integer;
  v_active boolean;

  v_subtotal integer := 0;
  v_discount integer := 0;
  v_total integer := 0;

  v_promotion_result jsonb;
  v_promotion_id uuid;
  v_promotion_code text;

  v_promotion promotions%rowtype;

begin

  /*
    ============================================================
    1. VALIDATE ORDER INPUT
    ============================================================
  */

  if p_cart is null
     or jsonb_array_length(p_cart) = 0 then

    raise exception 'El carrito está vacío';

  end if;


  if p_payment_method not in (
    'tarjeta',
    'transferencia'
  ) then

    raise exception
      'Método de pago no válido';

  end if;


  if p_order_type <> 'retiro' then

    raise exception
      'Tipo de pedido no válido';

  end if;


  /*
    ============================================================
    2. VALIDATE LOCATION
    ============================================================
  */

  if not exists (
    select 1
    from locations
    where id = p_location_id
      and active = true
  ) then

    raise exception
      'El local seleccionado no existe o no está activo';

  end if;


  /*
    ============================================================
    3. CALCULATE REAL SUBTOTAL FROM DATABASE
       Never trust browser prices.
    ============================================================
  */

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;
    v_name := v_item->'product'->>'name';
    v_option := v_item->>'option';

    if v_product_id is null then
      raise exception 'Producto inválido';
    end if;


    if v_quantity is null
       or v_quantity <= 0 then

      raise exception
        'Cantidad inválida para %',
        coalesce(v_name, v_product_id);

    end if;


    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;


    if not found then

      raise exception
        'El producto % no existe o no está activo',
        coalesce(v_name, v_product_id);

    end if;


    v_subtotal :=
      v_subtotal + (v_price * v_quantity);

  end loop;


  /*
    ============================================================
    4. APPLY PROMOTION
    ============================================================
  */

  v_promotion_result := apply_promotion(
    nullif(trim(p_promotion_code), ''),
    p_cart,
    p_customer_id,
    p_location_id,
    'online'
  );


  if coalesce(
       (v_promotion_result->>'valid')::boolean,
       false
     ) then

    v_promotion_id :=
      (v_promotion_result->'promotion'->>'id')::uuid;

    v_promotion_code :=
      v_promotion_result->'promotion'->>'code';

    v_discount :=
      coalesce(
        (v_promotion_result->>'discount')::integer,
        0
      );

  else

    if nullif(trim(p_promotion_code), '') is not null then

      raise exception
        '%',
        coalesce(
          v_promotion_result->>'error',
          'La promoción no es válida'
        );

    end if;

    v_discount := 0;

  end if;


  /*
    ============================================================
    5. LOCK PROMOTION + RECHECK USAGE
    ============================================================
  */

  if v_promotion_id is not null then

    select *
    into v_promotion
    from promotions
    where id = v_promotion_id
    for update;


    if not found then
      raise exception 'Promoción no encontrada';
    end if;


    if v_promotion.usage_limit is not null
       and v_promotion.usage_count >= v_promotion.usage_limit then

      raise exception
        'Esta promoción ya alcanzó su límite de uso';

    end if;


    if v_promotion.one_per_customer then

      if p_customer_id is null then

        raise exception
          'Debes identificarte como cliente para usar esta promoción';

      end if;


      if exists (
        select 1
        from promotion_redemptions
        where promotion_id = v_promotion.id
          and customer_id = p_customer_id
      ) then

        raise exception
          'Ya utilizaste esta promoción anteriormente';

      end if;

    end if;

  end if;


  /*
    ============================================================
    6. CALCULATE FINAL TOTAL SERVER-SIDE
       p_total from the browser is intentionally ignored.
    ============================================================
  */

  v_total :=
    greatest(
      v_subtotal - v_discount,
      0
    );


  /*
    ============================================================
    7. CREATE ORDER
    ============================================================
  */

  insert into orders (
    order_type,
    order_time,
    payment_method,
    total,
    subtotal,
    discount_total,
    promotion_id,
    promotion_code,
    status,
    location_id,
    customer_id
  )
  values (
    p_order_type,

    case
      when p_order_time is null then null
      when p_order_time = '' then null
      else p_order_time::timestamptz
    end,

    p_payment_method,

    v_total,
    v_subtotal,
    v_discount,
    v_promotion_id,
    v_promotion_code,

    'pending',

    p_location_id,
    p_customer_id
  )
  returning id, order_number
  into v_order_id, v_order_number;


  /*
    ============================================================
    8. VALIDATE + DEDUCT INVENTORY
    ============================================================
  */

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;
    v_name := v_item->'product'->>'name';
    v_option := v_item->>'option';


    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;


    if not found then

      raise exception
        'El producto % no existe o no está activo',
        coalesce(v_name, v_product_id);

    end if;


    select stock, active
    into v_stock, v_active
    from inventory
    where product_id = v_product_id
      and location_id = p_location_id
    for update;


    if not found then

      raise exception
        'El producto % no está configurado para este local',
        coalesce(v_name, v_product_id);

    end if;


    if not v_active then

      raise exception
        '% no está disponible en este local',
        coalesce(v_name, v_product_id);

    end if;


    if v_quantity > v_stock then

      raise exception
        'No hay suficiente stock de % para completar tu pedido',
        coalesce(v_name, v_product_id);

    end if;


    /*
      Insert order item using DB price.
    */

    insert into order_items (
      order_id,
      product_id,
      product_name,
      quantity,
      unit_price,
      option
    )
    values (
      v_order_id,
      v_product_id,
      v_name,
      v_quantity,
      v_price,
      v_option
    );


    /*
      Deduct stock.
    */

    update inventory
    set
      stock = stock - v_quantity,
      updated_at = now()
    where product_id = v_product_id
      and location_id = p_location_id;


    /*
      Record inventory movement.
    */

    perform record_inventory_movement(
      v_product_id,
      p_location_id,
      -v_quantity,
      'Pedido online'
    );

  end loop;


  /*
    ============================================================
    9. RECORD PROMOTION REDEMPTION
    ============================================================
  */

  if v_promotion_id is not null
     and v_discount > 0 then

    insert into promotion_redemptions (
      promotion_id,
      customer_id,
      order_id,
      discount_amount
    )
    values (
      v_promotion_id,
      p_customer_id,
      v_order_id,
      v_discount
    );


    update promotions
    set usage_count = usage_count + 1
    where id = v_promotion_id;

  end if;


  /*
    ============================================================
    10. RETURN
    ============================================================
  */

  return jsonb_build_object(
    'success', true,
    'orderId', v_order_id,
    'orderNumber', v_order_number,
    'subtotal', v_subtotal,
    'discount', v_discount,
    'total', v_total,
    'promotionId', v_promotion_id,
    'promotionCode', v_promotion_code
  );


exception
  when others then
    raise;

end;

$$;


ALTER FUNCTION "public"."create_online_order"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid", "p_order_type" "text", "p_order_time" "text", "p_promotion_code" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_order_id uuid;
  v_order_number bigint;

  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_name text;
  v_price integer;
  v_option text;

  v_stock integer;
  v_active boolean;

  v_subtotal integer := 0;

begin

  /* ============================================================
     1. VALIDATE CART
     ============================================================ */

  if p_cart is null
     or jsonb_array_length(p_cart) = 0 then

    raise exception 'El carrito está vacío';

  end if;


  /* ============================================================
     2. VALIDATE PAYMENT METHOD
     ============================================================ */

  if p_payment_method not in (
    'efectivo',
    'transferencia'
  ) then

    raise exception 'Método de pago no válido';

  end if;


  /* ============================================================
     3. VALIDATE LOCATION
     ============================================================ */

  if not exists (
    select 1
    from locations
    where id = p_location_id
      and active = true
  ) then

    raise exception 'El local no existe o está inactivo';

  end if;


  /* ============================================================
     4. CALCULATE REAL SUBTOTAL FROM DATABASE
        Never trust prices coming from the browser.
     ============================================================ */

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;
    v_name := v_item->'product'->>'name';
    v_option := v_item->>'option';


    if v_product_id is null then
      raise exception 'Producto inválido';
    end if;


    if v_quantity is null
       or v_quantity <= 0 then

      raise exception
        'Cantidad inválida para %',
        coalesce(v_name, v_product_id);

    end if;


    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;


    if not found then

      raise exception
        'El producto % no existe o no está activo',
        coalesce(v_name, v_product_id);

    end if;


    v_subtotal :=
      v_subtotal + (v_price * v_quantity);

  end loop;


  /* ============================================================
     5. CREATE ORDER
     ============================================================ */

  insert into orders (
    order_type,
    payment_method,
    total,
    subtotal,
    discount_total,
    status,
    location_id,
    customer_id
  )
  values (
    'presencial',
    p_payment_method,
    v_subtotal,
    v_subtotal,
    0,
    'completed',
    p_location_id,
    null
  )
  returning id, order_number
  into v_order_id, v_order_number;


  /* ============================================================
     6. VALIDATE + DEDUCT INVENTORY
     ============================================================ */

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;
    v_name := v_item->'product'->>'name';
    v_option := v_item->>'option';


    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;


    if not found then

      raise exception
        'El producto % no existe o no está activo',
        coalesce(v_name, v_product_id);

    end if;


    /*
      Lock inventory row so two POS operations
      cannot sell the same stock simultaneously.
    */

    select stock, active
    into v_stock, v_active
    from inventory
    where product_id = v_product_id
      and location_id = p_location_id
    for update;


    if not found then

      raise exception
        'El producto % no está configurado para este local',
        coalesce(v_name, v_product_id);

    end if;


    if not v_active then

      raise exception
        '% no está disponible en este local',
        coalesce(v_name, v_product_id);

    end if;


    if v_quantity > v_stock then

      raise exception
        'No hay suficiente stock de %',
        coalesce(v_name, v_product_id);

    end if;


    /* Create historical order item */

    insert into order_items (
      order_id,
      product_id,
      product_name,
      quantity,
      unit_price,
      option
    )
    values (
      v_order_id,
      v_product_id,
      v_name,
      v_quantity,
      v_price,
      v_option
    );


    /* Deduct stock */

    update inventory
    set
      stock = stock - v_quantity,
      updated_at = now()
    where product_id = v_product_id
      and location_id = p_location_id;


    /* Record movement */

    perform record_inventory_movement(
      v_product_id,
      p_location_id,
      -v_quantity,
      'Venta presencial'
    );

  end loop;


  /* ============================================================
     7. RETURN
     ============================================================ */

  return jsonb_build_object(
    'success', true,
    'orderId', v_order_id,
    'orderNumber', v_order_number,
    'subtotal', v_subtotal,
    'discount', 0,
    'total', v_subtotal
  );


exception
  when others then
    raise;
end;
$$;


ALTER FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_order_id uuid;
  v_order_number bigint;

  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_name text;
  v_price integer;
  v_option text;

  v_stock integer;
  v_active boolean;

  v_subtotal integer := 0;

begin

  /* ============================================================
     1. VALIDATE CART
     ============================================================ */

  if p_cart is null
     or jsonb_array_length(p_cart) = 0 then

    raise exception 'El carrito está vacío';

  end if;


  /* ============================================================
     2. VALIDATE PAYMENT METHOD
     ============================================================ */

  if p_payment_method not in (
    'efectivo',
    'transferencia'
  ) then

    raise exception 'Método de pago no válido';

  end if;


  /* ============================================================
     3. VALIDATE LOCATION
     ============================================================ */

  if not exists (
    select 1
    from locations
    where id = p_location_id
      and active = true
  ) then

    raise exception 'El local no existe o está inactivo';

  end if;


  /* ============================================================
     4. VALIDATE CUSTOMER
     ============================================================ */

  if p_customer_id is not null then

    if not exists (
      select 1
      from customers
      where id = p_customer_id
    ) then

      raise exception 'El cliente no existe';

    end if;

  end if;


  /* ============================================================
     5. CALCULATE REAL SUBTOTAL FROM DATABASE
     ============================================================ */

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;
    v_name := v_item->'product'->>'name';
    v_option := v_item->>'option';


    if v_product_id is null then
      raise exception 'Producto inválido';
    end if;


    if v_quantity is null
       or v_quantity <= 0 then

      raise exception
        'Cantidad inválida para %',
        coalesce(v_name, v_product_id);

    end if;


    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;


    if not found then

      raise exception
        'El producto % no existe o no está activo',
        coalesce(v_name, v_product_id);

    end if;


    v_subtotal :=
      v_subtotal + (v_price * v_quantity);

  end loop;


  /* ============================================================
     6. CREATE ORDER
     ============================================================ */

  insert into orders (
    order_type,
    payment_method,
    total,
    subtotal,
    discount_total,
    status,
    location_id,
    customer_id
  )
  values (
    'presencial',
    p_payment_method,
    v_subtotal,
    v_subtotal,
    0,
    'completed',
    p_location_id,
    p_customer_id
  )
  returning id, order_number
  into v_order_id, v_order_number;


  /* ============================================================
     7. VALIDATE + DEDUCT INVENTORY
     ============================================================ */

  for v_item in
    select *
    from jsonb_array_elements(p_cart)
  loop

    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;
    v_name := v_item->'product'->>'name';
    v_option := v_item->>'option';


    select price
    into v_price
    from products
    where id = v_product_id
      and active = true;


    if not found then

      raise exception
        'El producto % no existe o no está activo',
        coalesce(v_name, v_product_id);

    end if;


    select stock, active
    into v_stock, v_active
    from inventory
    where product_id = v_product_id
      and location_id = p_location_id
    for update;


    if not found then

      raise exception
        'El producto % no está configurado para este local',
        coalesce(v_name, v_product_id);

    end if;


    if not v_active then

      raise exception
        '% no está disponible en este local',
        coalesce(v_name, v_product_id);

    end if;


    if v_quantity > v_stock then

      raise exception
        'No hay suficiente stock de %',
        coalesce(v_name, v_product_id);

    end if;


    insert into order_items (
      order_id,
      product_id,
      product_name,
      quantity,
      unit_price,
      option
    )
    values (
      v_order_id,
      v_product_id,
      v_name,
      v_quantity,
      v_price,
      v_option
    );


    update inventory
    set
      stock = stock - v_quantity,
      updated_at = now()
    where product_id = v_product_id
      and location_id = p_location_id;


    perform record_inventory_movement(
      v_product_id,
      p_location_id,
      -v_quantity,
      'Venta presencial'
    );

  end loop;


  /* ============================================================
     8. RETURN
     ============================================================ */

  return jsonb_build_object(
    'success', true,
    'orderId', v_order_id,
    'orderNumber', v_order_number,
    'subtotal', v_subtotal,
    'discount', 0,
    'total', v_subtotal
  );


exception
  when others then
    raise;
end;
$$;


ALTER FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_pos_sale"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_order_id uuid;
  v_order_number bigint;
  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_name text;
  v_price integer;
  v_stock integer;
  v_active boolean;
begin
  -- Crear la venta primero
  insert into orders (
    order_type,
    payment_method,
    total,
    status,
    location_id,
    customer_id
  )
  values (
    'presencial',
    p_payment_method,
    p_total,
    'completed',
    p_location_id,
    p_customer_id
  )
  returning id, order_number
  into v_order_id, v_order_number;

  -- Procesar cada producto
  for v_item in
    select * from jsonb_array_elements(p_cart)
  loop
    v_product_id := v_item->>'productId';
    v_quantity := (v_item->>'quantity')::integer;
    v_name := v_item->>'name';
    v_price := (v_item->>'price')::integer;

    -- Validaciones básicas
    if v_quantity <= 0 then
      raise exception 'Cantidad inválida para %', v_name;
    end if;

    -- Bloquear el inventario mientras se procesa la venta
    select stock, active
    into v_stock, v_active
    from inventory
    where product_id = v_product_id
      and location_id = p_location_id
    for update;

    if not found then
      raise exception
        'El producto % no está configurado para este local',
        v_name;
    end if;

    if not v_active then
      raise exception
        '% no está disponible en este local',
        v_name;
    end if;

    if v_quantity > v_stock then
      raise exception
        'No hay suficiente stock de %. Disponible: %',
        v_name,
        v_stock;
    end if;

    -- Guardar producto vendido
    insert into order_items (
      order_id,
      product_id,
      product_name,
      quantity,
      unit_price
    )
    values (
      v_order_id,
      v_product_id,
      v_name,
      v_quantity,
      v_price
    );

    -- Descontar stock
    update inventory
    set
      stock = stock - v_quantity,
      updated_at = now()
    where product_id = v_product_id
      and location_id = p_location_id;
  end loop;

  return jsonb_build_object(
    'success', true,
    'orderId', v_order_id,
    'orderNumber', v_order_number
  );

exception
  when others then
    raise;
end;
$$;


ALTER FUNCTION "public"."create_pos_sale"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category" "text", "p_price" integer, "p_image" "text", "p_active" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_product jsonb;
begin
  if trim(p_id) = '' then
    raise exception 'El ID del producto es obligatorio';
  end if;

  if trim(p_name) = '' then
    raise exception 'El nombre del producto es obligatorio';
  end if;

  if trim(p_category) = '' then
    raise exception 'La categoría es obligatoria';
  end if;

  if p_price < 0 then
    raise exception 'El precio no puede ser negativo';
  end if;

  insert into products (
    id,
    name,
    category,
    price,
    image,
    active
  )
  values (
    trim(p_id),
    trim(p_name),
    trim(p_category),
    p_price,
    nullif(trim(p_image), ''),
    coalesce(p_active, true)
  )
  returning jsonb_build_object(
    'id', id,
    'name', name,
    'category', category,
    'price', price,
    'image', image,
    'active', active,
    'created_at', created_at
  )
  into v_product;

  insert into inventory (
    product_id,
    location_id,
    stock,
    active
  )
  select
    trim(p_id),
    id,
    0,
    true
  from locations
  where active = true;

  return v_product;
end;
$$;


ALTER FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category" "text", "p_price" integer, "p_image" "text", "p_active" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category_id" "uuid", "p_price" integer, "p_image" "text", "p_active" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_product jsonb;
begin
  if trim(p_id) = '' then
    raise exception 'El ID del producto es obligatorio';
  end if;

  if trim(p_name) = '' then
    raise exception 'El nombre del producto es obligatorio';
  end if;

  if p_category_id is null then
    raise exception 'La categoría es obligatoria';
  end if;

  if p_price < 0 then
    raise exception 'El precio no puede ser negativo';
  end if;

  if not exists (
    select 1
    from categories
    where id = p_category_id
      and active = true
  ) then
    raise exception 'La categoría no existe o está inactiva';
  end if;

  insert into products (
    id,
    name,
    category_id,
    price,
    image,
    active
  )
  values (
    trim(p_id),
    trim(p_name),
    p_category_id,
    p_price,
    nullif(trim(p_image), ''),
    coalesce(p_active, true)
  )
  returning jsonb_build_object(
    'id', id,
    'name', name,
    'category_id', category_id,
    'price', price,
    'image', image,
    'active', active,
    'created_at', created_at
  )
  into v_product;

  insert into inventory (
    product_id,
    location_id,
    stock,
    active
  )
  select
    trim(p_id),
    id,
    0,
    true
  from locations
  where active = true;

  return v_product;
end;
$$;


ALTER FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category_id" "uuid", "p_price" integer, "p_image" "text", "p_active" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."record_inventory_movement"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if p_quantity_change = 0 then
    raise exception 'El cambio de inventario no puede ser 0';
  end if;

  insert into inventory_movements (
    product_id,
    location_id,
    quantity_change,
    reason
  )
  values (
    p_product_id,
    p_location_id,
    p_quantity_change,
    p_reason
  );
end;
$$;


ALTER FUNCTION "public"."record_inventory_movement"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."save_promotion"("p_id" "uuid", "p_code" "text", "p_name" "text", "p_type" "text", "p_discount_value" integer, "p_minimum_purchase" integer, "p_max_discount" integer, "p_starts_at" timestamp with time zone, "p_expires_at" timestamp with time zone, "p_usage_limit" integer, "p_one_per_customer" boolean, "p_automatic" boolean, "p_active" boolean, "p_buy_quantity" integer, "p_free_quantity" integer, "p_location_id" "uuid", "p_channel" "text", "p_description" "text", "p_product_ids" "text"[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_id uuid;
  v_promotion jsonb;
  v_code text;
begin
  v_code := nullif(upper(trim(coalesce(p_code, ''))), '');

  if trim(coalesce(p_name, '')) = '' then
    raise exception 'El nombre de la promoción es obligatorio';
  end if;

  if p_type not in ('percentage', 'fixed', '3x2') then
    raise exception 'Tipo de promoción no válido';
  end if;

  if p_channel not in ('online', 'pos', 'both') then
    raise exception 'Canal no válido';
  end if;

  if p_automatic and v_code is not null then
    raise exception 'Una promoción automática no puede tener código';
  end if;

  if not p_automatic and v_code is null then
    raise exception 'Una promoción con código debe tener código';
  end if;

  if p_type in ('percentage', 'fixed')
     and (p_discount_value is null or p_discount_value <= 0) then
    raise exception 'El descuento debe ser mayor que 0';
  end if;

  if p_type = 'percentage'
     and p_discount_value > 100 then
    raise exception 'El porcentaje no puede ser mayor que 100';
  end if;

  if p_type = '3x2' then
    if p_buy_quantity is null or p_buy_quantity <= 0 then
      raise exception 'La cantidad de compra es obligatoria';
    end if;

    if p_free_quantity is null or p_free_quantity <= 0 then
      raise exception 'La cantidad gratis es obligatoria';
    end if;

    if p_buy_quantity <> 3 or p_free_quantity <> 1 then
      raise exception 'Actualmente solo se permite 3x2';
    end if;

    if coalesce(array_length(p_product_ids, 1), 0) = 0 then
      raise exception 'Debes seleccionar al menos un producto para el 3x2';
    end if;
  end if;

  if coalesce(p_minimum_purchase, 0) < 0 then
    raise exception 'El mínimo de compra no puede ser negativo';
  end if;

  if p_max_discount is not null and p_max_discount <= 0 then
    raise exception 'El descuento máximo debe ser mayor que 0';
  end if;

  if p_usage_limit is not null and p_usage_limit <= 0 then
    raise exception 'El límite de usos debe ser mayor que 0';
  end if;

  if p_starts_at is not null
     and p_expires_at is not null
     and p_expires_at <= p_starts_at then
    raise exception 'La fecha de término debe ser posterior al inicio';
  end if;

  if p_location_id is not null
     and not exists (
       select 1
       from locations
       where id = p_location_id
         and active = true
     ) then
    raise exception 'El local seleccionado no existe o está inactivo';
  end if;

  if v_code is not null then
    if exists (
      select 1
      from promotions
      where upper(code) = v_code
        and (p_id is null or id <> p_id)
    ) then
      raise exception 'Ya existe una promoción con ese código';
    end if;
  end if;

  if p_id is null then

    insert into promotions (
      code,
      name,
      type,
      discount_value,
      minimum_purchase,
      max_discount,
      starts_at,
      expires_at,
      usage_limit,
      one_per_customer,
      automatic,
      active,
      buy_quantity,
      free_quantity,
      location_id,
      channel,
      description
    )
    values (
      v_code,
      trim(p_name),
      p_type,
      case
        when p_type = '3x2' then null
        else p_discount_value
      end,
      coalesce(p_minimum_purchase, 0),
      case
        when p_type = 'percentage' then p_max_discount
        else null
      end,
      p_starts_at,
      p_expires_at,
      p_usage_limit,
      coalesce(p_one_per_customer, false),
      coalesce(p_automatic, false),
      coalesce(p_active, true),
      case
        when p_type = '3x2' then p_buy_quantity
        else null
      end,
      case
        when p_type = '3x2' then p_free_quantity
        else null
      end,
      p_location_id,
      p_channel,
      nullif(trim(coalesce(p_description, '')), '')
    )
    returning id into v_id;

  else

    update promotions
    set
      code = v_code,
      name = trim(p_name),
      type = p_type,
      discount_value = case
        when p_type = '3x2' then null
        else p_discount_value
      end,
      minimum_purchase = coalesce(p_minimum_purchase, 0),
      max_discount = case
        when p_type = 'percentage' then p_max_discount
        else null
      end,
      starts_at = p_starts_at,
      expires_at = p_expires_at,
      usage_limit = p_usage_limit,
      one_per_customer = coalesce(p_one_per_customer, false),
      automatic = coalesce(p_automatic, false),
      active = coalesce(p_active, true),
      buy_quantity = case
        when p_type = '3x2' then p_buy_quantity
        else null
      end,
      free_quantity = case
        when p_type = '3x2' then p_free_quantity
        else null
      end,
      location_id = p_location_id,
      channel = p_channel,
      description = nullif(trim(coalesce(p_description, '')), '')
    where id = p_id
    returning id into v_id;

    if not found then
      raise exception 'Promoción no encontrada';
    end if;

    delete from promotion_products
    where promotion_id = v_id;

  end if;

  if p_type = '3x2' then
    insert into promotion_products (
      promotion_id,
      product_id
    )
    select
      v_id,
      product_id
    from unnest(p_product_ids) as product_id
    where exists (
      select 1
      from products
      where products.id = product_id
        and products.active = true
    )
    on conflict do nothing;
  end if;

  select jsonb_build_object(
    'id', id,
    'code', code,
    'name', name,
    'type', type,
    'discount_value', discount_value,
    'minimum_purchase', minimum_purchase,
    'max_discount', max_discount,
    'starts_at', starts_at,
    'expires_at', expires_at,
    'usage_limit', usage_limit,
    'one_per_customer', one_per_customer,
    'automatic', automatic,
    'active', active,
    'buy_quantity', buy_quantity,
    'free_quantity', free_quantity,
    'location_id', location_id,
    'channel', channel,
    'description', description,
    'usage_count', usage_count
  )
  into v_promotion
  from promotions
  where id = v_id;

  return v_promotion;
end;
$$;


ALTER FUNCTION "public"."save_promotion"("p_id" "uuid", "p_code" "text", "p_name" "text", "p_type" "text", "p_discount_value" integer, "p_minimum_purchase" integer, "p_max_discount" integer, "p_starts_at" timestamp with time zone, "p_expires_at" timestamp with time zone, "p_usage_limit" integer, "p_one_per_customer" boolean, "p_automatic" boolean, "p_active" boolean, "p_buy_quantity" integer, "p_free_quantity" integer, "p_location_id" "uuid", "p_channel" "text", "p_description" "text", "p_product_ids" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_promotion"("p_code" "text", "p_customer_id" "uuid" DEFAULT NULL::"uuid", "p_location_id" "uuid" DEFAULT NULL::"uuid", "p_channel" "text" DEFAULT 'online'::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_promotion promotions%rowtype;
  v_redemption_exists boolean;
  v_customer_allowed boolean;
begin

  if p_code is null or trim(p_code) = '' then
    return jsonb_build_object(
      'valid', false,
      'error', 'Debes ingresar un código promocional.'
    );
  end if;

  if p_channel not in ('online', 'pos') then
    return jsonb_build_object(
      'valid', false,
      'error', 'Canal de venta no válido.'
    );
  end if;

  select *
  into v_promotion
  from promotions
  where upper(code) = upper(trim(p_code))
  limit 1;

  if not found then
    return jsonb_build_object(
      'valid', false,
      'error', 'El código promocional no existe.'
    );
  end if;

  if not v_promotion.active then
    return jsonb_build_object(
      'valid', false,
      'error', 'Esta promoción no está activa.'
    );
  end if;

  if v_promotion.automatic then
    return jsonb_build_object(
      'valid', false,
      'error', 'Esta promoción se aplica automáticamente.'
    );
  end if;

  if v_promotion.starts_at is not null
     and now() < v_promotion.starts_at then
    return jsonb_build_object(
      'valid', false,
      'error', 'Esta promoción todavía no está disponible.'
    );
  end if;

  if v_promotion.expires_at is not null
     and now() > v_promotion.expires_at then
    return jsonb_build_object(
      'valid', false,
      'error', 'Esta promoción ya expiró.'
    );
  end if;

  if v_promotion.channel <> 'both'
     and v_promotion.channel <> p_channel then
    return jsonb_build_object(
      'valid', false,
      'error', 'Esta promoción no está disponible en este canal.'
    );
  end if;

  if v_promotion.location_id is not null
     and v_promotion.location_id <> p_location_id then
    return jsonb_build_object(
      'valid', false,
      'error', 'Esta promoción no está disponible en este local.'
    );
  end if;

  if v_promotion.usage_limit is not null
     and v_promotion.usage_count >= v_promotion.usage_limit then
    return jsonb_build_object(
      'valid', false,
      'error', 'Esta promoción ya alcanzó su límite de usos.'
    );
  end if;

  if v_promotion.one_per_customer then

    if p_customer_id is null then
      return jsonb_build_object(
        'valid', false,
        'error', 'Debes identificarte como cliente para usar esta promoción.'
      );
    end if;

    select exists (
      select 1
      from promotion_redemptions
      where promotion_id = v_promotion.id
        and customer_id = p_customer_id
    )
    into v_redemption_exists;

    if v_redemption_exists then
      return jsonb_build_object(
        'valid', false,
        'error', 'Ya utilizaste esta promoción.'
      );
    end if;

  end if;

  select exists (
    select 1
    from promotion_customers
    where promotion_id = v_promotion.id
      and customer_id = p_customer_id
  )
  into v_customer_allowed;

  if exists (
    select 1
    from promotion_customers
    where promotion_id = v_promotion.id
  ) then

    if p_customer_id is null or not v_customer_allowed then
      return jsonb_build_object(
        'valid', false,
        'error', 'Esta promoción no está disponible para este cliente.'
      );
    end if;

  end if;

  return jsonb_build_object(
    'valid', true,
    'promotion', jsonb_build_object(
      'id', v_promotion.id,
      'code', v_promotion.code,
      'name', v_promotion.name,
      'type', v_promotion.type,
      'discountValue', v_promotion.discount_value,
      'minimumPurchase', v_promotion.minimum_purchase,
      'maxDiscount', v_promotion.max_discount
    )
  );

end;
$$;


ALTER FUNCTION "public"."validate_promotion"("p_code" "text", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text") OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."admin_users" (
    "user_id" "uuid" NOT NULL,
    "role" "text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "admin_users_role_check" CHECK (("role" = ANY (ARRAY['admin'::"text", 'pos'::"text"])))
);


ALTER TABLE "public"."admin_users" OWNER TO "postgres";


COMMENT ON TABLE "public"."admin_users" IS 'Server-managed authorization directory for Hanami admin and POS access.';



COMMENT ON COLUMN "public"."admin_users"."role" IS 'Application role; never sourced from user-editable Auth metadata.';



CREATE TABLE IF NOT EXISTS "public"."categories" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "display_order" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."categories" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."customers" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "phone" "text" NOT NULL,
    "email" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "hanami_id" "text",
    "birthday" "date",
    "marketing_consent" boolean DEFAULT false NOT NULL,
    "marketing_consent_at" timestamp with time zone
);


ALTER TABLE "public"."customers" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."inventory" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "product_id" "text" NOT NULL,
    "location_id" "uuid" NOT NULL,
    "stock" integer DEFAULT 0 NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "active" boolean DEFAULT true NOT NULL
);


ALTER TABLE "public"."inventory" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."inventory_movements" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "product_id" "text" NOT NULL,
    "location_id" "uuid" NOT NULL,
    "quantity_change" integer NOT NULL,
    "reason" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "inventory_movements_quantity_change_check" CHECK (("quantity_change" <> 0))
);


ALTER TABLE "public"."inventory_movements" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."locations" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."locations" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."order_items" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "order_id" "uuid" NOT NULL,
    "product_id" "text" NOT NULL,
    "product_name" "text" NOT NULL,
    "quantity" integer NOT NULL,
    "unit_price" integer NOT NULL,
    "option" "text"
);


ALTER TABLE "public"."order_items" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."orders" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "order_number" bigint NOT NULL,
    "customer_id" "uuid",
    "order_type" "text" DEFAULT 'retiro'::"text" NOT NULL,
    "order_time" timestamp with time zone,
    "payment_method" "text" NOT NULL,
    "total" integer NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "location_id" "uuid",
    "subtotal" integer,
    "discount_total" integer DEFAULT 0 NOT NULL,
    "promotion_id" "uuid",
    "promotion_code" "text"
);


ALTER TABLE "public"."orders" OWNER TO "postgres";


ALTER TABLE "public"."orders" ALTER COLUMN "order_number" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."orders_order_number_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."privacy_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "customer_id" "uuid",
    "name" "text" NOT NULL,
    "email" "text" NOT NULL,
    "phone" "text",
    "request_type" "text" NOT NULL,
    "message" "text",
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "resolved_at" timestamp with time zone,
    CONSTRAINT "privacy_requests_request_type_check" CHECK (("request_type" = ANY (ARRAY['access'::"text", 'rectification'::"text", 'deletion'::"text", 'objection'::"text", 'portability'::"text", 'marketing_unsubscribe'::"text"]))),
    CONSTRAINT "privacy_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'in_review'::"text", 'completed'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."privacy_requests" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."products" (
    "id" "text" NOT NULL,
    "name" "text" NOT NULL,
    "price" integer NOT NULL,
    "image" "text",
    "stock" integer DEFAULT 0 NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "category_id" "uuid" NOT NULL
);


ALTER TABLE "public"."products" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promotion_customers" (
    "promotion_id" "uuid" NOT NULL,
    "customer_id" "uuid" NOT NULL
);


ALTER TABLE "public"."promotion_customers" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promotion_group_products" (
    "group_id" "uuid" NOT NULL,
    "product_id" "text" NOT NULL
);


ALTER TABLE "public"."promotion_group_products" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promotion_groups" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "promotion_id" "uuid" NOT NULL,
    "name" "text" NOT NULL,
    "group_order" integer DEFAULT 1 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."promotion_groups" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promotion_products" (
    "promotion_id" "uuid" NOT NULL,
    "product_id" "text" NOT NULL
);


ALTER TABLE "public"."promotion_products" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promotion_redemptions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "promotion_id" "uuid" NOT NULL,
    "customer_id" "uuid",
    "order_id" "uuid" NOT NULL,
    "discount_amount" integer NOT NULL,
    "redeemed_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."promotion_redemptions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promotions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "code" "text",
    "name" "text" NOT NULL,
    "type" "text" NOT NULL,
    "discount_value" integer,
    "minimum_purchase" integer DEFAULT 0,
    "max_discount" integer,
    "starts_at" timestamp with time zone,
    "expires_at" timestamp with time zone,
    "usage_limit" integer,
    "one_per_customer" boolean DEFAULT false NOT NULL,
    "automatic" boolean DEFAULT false NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "buy_quantity" integer,
    "free_quantity" integer,
    "location_id" "uuid",
    "channel" "text" DEFAULT 'both'::"text" NOT NULL,
    "stackable" boolean DEFAULT false NOT NULL,
    "description" "text",
    "usage_count" integer DEFAULT 0 NOT NULL,
    "combo_price" integer,
    CONSTRAINT "promotions_3x2_quantities_check" CHECK ((("type" <> '3x2'::"text") OR (("buy_quantity" = 3) AND ("free_quantity" = 1)))),
    CONSTRAINT "promotions_channel_check" CHECK (("channel" = ANY (ARRAY['online'::"text", 'pos'::"text", 'both'::"text"]))),
    CONSTRAINT "promotions_discount_value_check" CHECK ((("discount_value" IS NULL) OR ("discount_value" >= 0))),
    CONSTRAINT "promotions_percentage_check" CHECK ((("type" <> 'percentage'::"text") OR (("discount_value" IS NOT NULL) AND (("discount_value" >= 0) AND ("discount_value" <= 100))))),
    CONSTRAINT "promotions_type_check" CHECK (("type" = ANY (ARRAY['percentage'::"text", 'fixed'::"text", '2x1'::"text", '3x2'::"text", 'quantity'::"text", 'combo'::"text"])))
);


ALTER TABLE "public"."promotions" OWNER TO "postgres";


ALTER TABLE ONLY "public"."admin_users"
    ADD CONSTRAINT "admin_users_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."categories"
    ADD CONSTRAINT "categories_name_key" UNIQUE ("name");



ALTER TABLE ONLY "public"."categories"
    ADD CONSTRAINT "categories_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."customers"
    ADD CONSTRAINT "customers_hanami_id_key" UNIQUE ("hanami_id");



ALTER TABLE ONLY "public"."customers"
    ADD CONSTRAINT "customers_phone_unique" UNIQUE ("phone");



ALTER TABLE ONLY "public"."customers"
    ADD CONSTRAINT "customers_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."inventory_movements"
    ADD CONSTRAINT "inventory_movements_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."inventory"
    ADD CONSTRAINT "inventory_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."inventory"
    ADD CONSTRAINT "inventory_product_id_location_id_key" UNIQUE ("product_id", "location_id");



ALTER TABLE ONLY "public"."locations"
    ADD CONSTRAINT "locations_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."order_items"
    ADD CONSTRAINT "order_items_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."orders"
    ADD CONSTRAINT "orders_order_number_key" UNIQUE ("order_number");



ALTER TABLE ONLY "public"."orders"
    ADD CONSTRAINT "orders_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."privacy_requests"
    ADD CONSTRAINT "privacy_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."products"
    ADD CONSTRAINT "products_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."promotion_customers"
    ADD CONSTRAINT "promotion_customers_pkey" PRIMARY KEY ("promotion_id", "customer_id");



ALTER TABLE ONLY "public"."promotion_group_products"
    ADD CONSTRAINT "promotion_group_products_pkey" PRIMARY KEY ("group_id", "product_id");



ALTER TABLE ONLY "public"."promotion_groups"
    ADD CONSTRAINT "promotion_groups_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."promotion_products"
    ADD CONSTRAINT "promotion_products_pkey" PRIMARY KEY ("promotion_id", "product_id");



ALTER TABLE ONLY "public"."promotion_redemptions"
    ADD CONSTRAINT "promotion_redemptions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."promotions"
    ADD CONSTRAINT "promotions_code_key" UNIQUE ("code");



ALTER TABLE ONLY "public"."promotions"
    ADD CONSTRAINT "promotions_pkey" PRIMARY KEY ("id");



CREATE UNIQUE INDEX "promotions_code_unique_upper" ON "public"."promotions" USING "btree" ("upper"("code")) WHERE ("code" IS NOT NULL);



ALTER TABLE ONLY "public"."admin_users"
    ADD CONSTRAINT "admin_users_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inventory"
    ADD CONSTRAINT "inventory_location_id_fkey" FOREIGN KEY ("location_id") REFERENCES "public"."locations"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inventory_movements"
    ADD CONSTRAINT "inventory_movements_location_id_fkey" FOREIGN KEY ("location_id") REFERENCES "public"."locations"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inventory_movements"
    ADD CONSTRAINT "inventory_movements_product_id_fkey" FOREIGN KEY ("product_id") REFERENCES "public"."products"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inventory"
    ADD CONSTRAINT "inventory_product_id_fkey" FOREIGN KEY ("product_id") REFERENCES "public"."products"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."order_items"
    ADD CONSTRAINT "order_items_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "public"."orders"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."orders"
    ADD CONSTRAINT "orders_customer_id_fkey" FOREIGN KEY ("customer_id") REFERENCES "public"."customers"("id");



ALTER TABLE ONLY "public"."orders"
    ADD CONSTRAINT "orders_location_id_fkey" FOREIGN KEY ("location_id") REFERENCES "public"."locations"("id");



ALTER TABLE ONLY "public"."orders"
    ADD CONSTRAINT "orders_promotion_id_fkey" FOREIGN KEY ("promotion_id") REFERENCES "public"."promotions"("id");



ALTER TABLE ONLY "public"."privacy_requests"
    ADD CONSTRAINT "privacy_requests_customer_id_fkey" FOREIGN KEY ("customer_id") REFERENCES "public"."customers"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."products"
    ADD CONSTRAINT "products_category_id_fkey" FOREIGN KEY ("category_id") REFERENCES "public"."categories"("id");



ALTER TABLE ONLY "public"."promotion_customers"
    ADD CONSTRAINT "promotion_customers_customer_id_fkey" FOREIGN KEY ("customer_id") REFERENCES "public"."customers"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_customers"
    ADD CONSTRAINT "promotion_customers_promotion_id_fkey" FOREIGN KEY ("promotion_id") REFERENCES "public"."promotions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_group_products"
    ADD CONSTRAINT "promotion_group_products_group_id_fkey" FOREIGN KEY ("group_id") REFERENCES "public"."promotion_groups"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_group_products"
    ADD CONSTRAINT "promotion_group_products_product_id_fkey" FOREIGN KEY ("product_id") REFERENCES "public"."products"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_groups"
    ADD CONSTRAINT "promotion_groups_promotion_id_fkey" FOREIGN KEY ("promotion_id") REFERENCES "public"."promotions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_products"
    ADD CONSTRAINT "promotion_products_product_id_fkey" FOREIGN KEY ("product_id") REFERENCES "public"."products"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_products"
    ADD CONSTRAINT "promotion_products_promotion_id_fkey" FOREIGN KEY ("promotion_id") REFERENCES "public"."promotions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_redemptions"
    ADD CONSTRAINT "promotion_redemptions_customer_id_fkey" FOREIGN KEY ("customer_id") REFERENCES "public"."customers"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."promotion_redemptions"
    ADD CONSTRAINT "promotion_redemptions_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "public"."orders"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotion_redemptions"
    ADD CONSTRAINT "promotion_redemptions_promotion_id_fkey" FOREIGN KEY ("promotion_id") REFERENCES "public"."promotions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promotions"
    ADD CONSTRAINT "promotions_location_id_fkey" FOREIGN KEY ("location_id") REFERENCES "public"."locations"("id");



CREATE POLICY "Users can read their own active admin directory row" ON "public"."admin_users" FOR SELECT TO "authenticated" USING (((( SELECT "auth"."uid"() AS "uid") = "user_id") AND ("active" = true)));



ALTER TABLE "public"."admin_users" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."categories" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."customers" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."inventory" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."inventory_movements" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."locations" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."order_items" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."orders" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."privacy_requests" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."products" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."promotion_customers" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."promotion_group_products" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."promotion_groups" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."promotion_products" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."promotion_redemptions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."promotions" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "public"."adjust_inventory"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."adjust_inventory"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."apply_promotion"("p_code" "text", "p_cart" "jsonb", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."apply_promotion"("p_code" "text", "p_cart" "jsonb", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."apply_promotion"("p_code" "text", "p_cart" "jsonb", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."calculate_3x2_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."calculate_3x2_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."calculate_combo_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."calculate_combo_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."calculate_promotion_discount"("p_promotion_id" "uuid", "p_subtotal" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."calculate_promotion_discount"("p_promotion_id" "uuid", "p_subtotal" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."calculate_quantity_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."calculate_quantity_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."calculate_quantity_discount"("p_promotion_id" "uuid", "p_cart" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."cancel_order"("p_order_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_order"("p_order_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_online_order"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid", "p_order_type" "text", "p_order_time" "text", "p_promotion_code" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_online_order"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid", "p_order_type" "text", "p_order_time" "text", "p_promotion_code" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_pos_order"("p_cart" "jsonb", "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_pos_sale"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_pos_sale"("p_cart" "jsonb", "p_total" integer, "p_payment_method" "text", "p_location_id" "uuid", "p_customer_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category" "text", "p_price" integer, "p_image" "text", "p_active" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category" "text", "p_price" integer, "p_image" "text", "p_active" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category_id" "uuid", "p_price" integer, "p_image" "text", "p_active" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_product_with_inventory"("p_id" "text", "p_name" "text", "p_category_id" "uuid", "p_price" integer, "p_image" "text", "p_active" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."record_inventory_movement"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."record_inventory_movement"("p_product_id" "text", "p_location_id" "uuid", "p_quantity_change" integer, "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."save_promotion"("p_id" "uuid", "p_code" "text", "p_name" "text", "p_type" "text", "p_discount_value" integer, "p_minimum_purchase" integer, "p_max_discount" integer, "p_starts_at" timestamp with time zone, "p_expires_at" timestamp with time zone, "p_usage_limit" integer, "p_one_per_customer" boolean, "p_automatic" boolean, "p_active" boolean, "p_buy_quantity" integer, "p_free_quantity" integer, "p_location_id" "uuid", "p_channel" "text", "p_description" "text", "p_product_ids" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_promotion"("p_id" "uuid", "p_code" "text", "p_name" "text", "p_type" "text", "p_discount_value" integer, "p_minimum_purchase" integer, "p_max_discount" integer, "p_starts_at" timestamp with time zone, "p_expires_at" timestamp with time zone, "p_usage_limit" integer, "p_one_per_customer" boolean, "p_automatic" boolean, "p_active" boolean, "p_buy_quantity" integer, "p_free_quantity" integer, "p_location_id" "uuid", "p_channel" "text", "p_description" "text", "p_product_ids" "text"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."validate_promotion"("p_code" "text", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."validate_promotion"("p_code" "text", "p_customer_id" "uuid", "p_location_id" "uuid", "p_channel" "text") TO "service_role";



GRANT ALL ON TABLE "public"."admin_users" TO "service_role";
GRANT SELECT ON TABLE "public"."admin_users" TO "authenticated";



GRANT ALL ON TABLE "public"."categories" TO "anon";
GRANT ALL ON TABLE "public"."categories" TO "authenticated";
GRANT ALL ON TABLE "public"."categories" TO "service_role";



GRANT ALL ON TABLE "public"."customers" TO "anon";
GRANT ALL ON TABLE "public"."customers" TO "authenticated";
GRANT ALL ON TABLE "public"."customers" TO "service_role";



GRANT ALL ON TABLE "public"."inventory" TO "anon";
GRANT ALL ON TABLE "public"."inventory" TO "authenticated";
GRANT ALL ON TABLE "public"."inventory" TO "service_role";



GRANT ALL ON TABLE "public"."inventory_movements" TO "anon";
GRANT ALL ON TABLE "public"."inventory_movements" TO "authenticated";
GRANT ALL ON TABLE "public"."inventory_movements" TO "service_role";



GRANT ALL ON TABLE "public"."locations" TO "anon";
GRANT ALL ON TABLE "public"."locations" TO "authenticated";
GRANT ALL ON TABLE "public"."locations" TO "service_role";



GRANT ALL ON TABLE "public"."order_items" TO "anon";
GRANT ALL ON TABLE "public"."order_items" TO "authenticated";
GRANT ALL ON TABLE "public"."order_items" TO "service_role";



GRANT ALL ON TABLE "public"."orders" TO "anon";
GRANT ALL ON TABLE "public"."orders" TO "authenticated";
GRANT ALL ON TABLE "public"."orders" TO "service_role";



GRANT ALL ON SEQUENCE "public"."orders_order_number_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."orders_order_number_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."orders_order_number_seq" TO "service_role";



GRANT ALL ON TABLE "public"."privacy_requests" TO "anon";
GRANT ALL ON TABLE "public"."privacy_requests" TO "authenticated";
GRANT ALL ON TABLE "public"."privacy_requests" TO "service_role";



GRANT ALL ON TABLE "public"."products" TO "anon";
GRANT ALL ON TABLE "public"."products" TO "authenticated";
GRANT ALL ON TABLE "public"."products" TO "service_role";



GRANT ALL ON TABLE "public"."promotion_customers" TO "anon";
GRANT ALL ON TABLE "public"."promotion_customers" TO "authenticated";
GRANT ALL ON TABLE "public"."promotion_customers" TO "service_role";



GRANT ALL ON TABLE "public"."promotion_group_products" TO "anon";
GRANT ALL ON TABLE "public"."promotion_group_products" TO "authenticated";
GRANT ALL ON TABLE "public"."promotion_group_products" TO "service_role";



GRANT ALL ON TABLE "public"."promotion_groups" TO "anon";
GRANT ALL ON TABLE "public"."promotion_groups" TO "authenticated";
GRANT ALL ON TABLE "public"."promotion_groups" TO "service_role";



GRANT ALL ON TABLE "public"."promotion_products" TO "anon";
GRANT ALL ON TABLE "public"."promotion_products" TO "authenticated";
GRANT ALL ON TABLE "public"."promotion_products" TO "service_role";



GRANT ALL ON TABLE "public"."promotion_redemptions" TO "anon";
GRANT ALL ON TABLE "public"."promotion_redemptions" TO "authenticated";
GRANT ALL ON TABLE "public"."promotion_redemptions" TO "service_role";



GRANT ALL ON TABLE "public"."promotions" TO "anon";
GRANT ALL ON TABLE "public"."promotions" TO "authenticated";
GRANT ALL ON TABLE "public"."promotions" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";


ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";
