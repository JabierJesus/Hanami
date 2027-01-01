-- Phase 3B.2A. ACLs only. No policy, function body, data or lifecycle changes.
begin;

-- The catalog uses Next server routes. Only membership is read via user JWTs.
revoke all privileges on table
  public.admin_users,
  public.categories,
  public.customers,
  public.inventory,
  public.inventory_movements,
  public.locations,
  public.order_items,
  public.orders,
  public.privacy_requests,
  public.products,
  public.promotion_customers,
  public.promotion_group_products,
  public.promotion_groups,
  public.promotion_products,
  public.promotion_redemptions,
  public.promotions
from public, anon, authenticated, service_role;
grant select on public.admin_users to authenticated;
grant select on public.categories, public.customers, public.inventory,
  public.inventory_movements, public.locations, public.order_items, public.orders,
  public.privacy_requests, public.products, public.promotion_products,
  public.promotions to service_role;
grant insert on public.customers, public.privacy_requests to service_role;
grant update on public.customers, public.products to service_role;
grant update (active, updated_at) on public.inventory to service_role;
grant update (status) on public.orders to service_role;

-- Admin-only reconciliation embed: join key plus the three displayed fields.
grant select (id, amount, status, provider_reference) on public.payments to service_role;

revoke all privileges on sequence public.orders_order_number_seq
  from public, anon, authenticated, service_role;
grant usage on sequence public.orders_order_number_seq to service_role;

-- Exact signatures only. Helpers run as the owning definer. No direct trigger calls.
revoke execute on function
  public._release_order_reservation(uuid, text, boolean),
  public.adjust_inventory(text, uuid, integer, text),
  public.apply_promotion(text, jsonb, uuid, uuid, text),
  public.approve_payment(uuid, text, integer, timestamp with time zone),
  public.calculate_3x2_discount(uuid, jsonb),
  public.calculate_combo_discount(uuid, jsonb),
  public.calculate_promotion_discount(uuid, integer),
  public.calculate_quantity_discount(uuid, jsonb),
  public.cancel_order(uuid),
  public.claim_online_order_idempotency(text, text),
  public.claim_payment_reconciliation(text, integer),
  public.cleanup_rate_limit_buckets(timestamp with time zone),
  public.commit_order_reservation(uuid),
  public.compensate_committed_reservation(uuid, text),
  public.consume_rate_limit(text, text, integer, integer),
  public.create_online_order(jsonb, integer, text, uuid, uuid, text, text, text),
  public.create_online_order(jsonb, integer, text, uuid, uuid, text, text, text, text, text, timestamp with time zone),
  public.create_payment_attempt(uuid, text, timestamp with time zone),
  public.create_pos_order(jsonb, text, uuid),
  public.create_pos_order(jsonb, text, uuid, uuid),
  public.create_pos_sale(jsonb, integer, text, uuid, uuid),
  public.create_product_with_inventory(text, text, text, integer, text, boolean),
  public.create_product_with_inventory(text, text, uuid, integer, text, boolean),
  public.enqueue_payment_reconciliation(uuid, text, text, text, jsonb),
  public.enqueue_reconciliation_from_event(),
  public.enqueue_reconciliation_from_payment(),
  public.expire_order_reservations(),
  public.expire_payment(uuid),
  public.get_payment_for_provider_reference(uuid, text),
  public.maintain_payment_reconciliation_queue(text),
  public.mark_payment_unknown(uuid, text),
  public.prevent_unpaid_online_fulfillment(),
  public.record_inventory_movement(text, uuid, integer, text),
  public.record_payment_event(text, text, text, uuid, jsonb),
  public.record_payment_refund(uuid, text),
  public.reject_payment(uuid, text),
  public.release_order_reservations(uuid, text),
  public.resolve_payment_reconciliation(uuid, text, text, text, text),
  public.save_promotion(uuid, text, text, text, integer, integer, integer, timestamp with time zone, timestamp with time zone, integer, boolean, boolean, boolean, integer, integer, uuid, text, text, text[]),
  public.schedule_payment_reconciliation_retry(uuid, text, integer, text),
  public.set_payment_provider_reference(uuid, text),
  public.touch_payment_updated_at(),
  public.transition_payment_event(text, text, text),
  public.validate_promotion(text, uuid, uuid, text)
from public, anon, authenticated, service_role;

-- Route handlers and existing Phase 1 / 2 server and scheduler contracts.
grant execute on function
  public.adjust_inventory(text, uuid, integer, text),
  public.apply_promotion(text, jsonb, uuid, uuid, text),
  public.approve_payment(uuid, text, integer, timestamp with time zone),
  public.cancel_order(uuid),
  public.claim_online_order_idempotency(text, text),
  public.claim_payment_reconciliation(text, integer),
  public.cleanup_rate_limit_buckets(timestamp with time zone),
  public.commit_order_reservation(uuid),
  public.compensate_committed_reservation(uuid, text),
  public.consume_rate_limit(text, text, integer, integer),
  public.create_online_order(jsonb, integer, text, uuid, uuid, text, text, text, text, text, timestamp with time zone),
  public.create_payment_attempt(uuid, text, timestamp with time zone),
  public.create_pos_order(jsonb, text, uuid, uuid),
  public.create_product_with_inventory(text, text, uuid, integer, text, boolean),
  public.enqueue_payment_reconciliation(uuid, text, text, text, jsonb),
  public.expire_order_reservations(),
  public.expire_payment(uuid),
  public.get_payment_for_provider_reference(uuid, text),
  public.maintain_payment_reconciliation_queue(text),
  public.mark_payment_unknown(uuid, text),
  public.record_payment_event(text, text, text, uuid, jsonb),
  public.record_payment_refund(uuid, text),
  public.reject_payment(uuid, text),
  public.release_order_reservations(uuid, text),
  public.resolve_payment_reconciliation(uuid, text, text, text, text),
  public.save_promotion(uuid, text, text, text, integer, integer, integer, timestamp with time zone, timestamp with time zone, integer, boolean, boolean, boolean, integer, integer, uuid, text, text, text[]),
  public.schedule_payment_reconciliation_retry(uuid, text, integer, text),
  public.set_payment_provider_reference(uuid, text),
  public.transition_payment_event(text, text, text)
to service_role;

-- The hosted event trigger is absent in the disposable baseline.
do $event$
begin
  if exists (select 1 from pg_proc where oid=to_regprocedure('public.rls_auto_enable()')
             and prorettype='event_trigger'::regtype and proowner='postgres'::regrole) then
    revoke execute on function public.rls_auto_enable() from public, anon, authenticated, service_role;
  end if;
end
$event$;

-- Per-schema revokes cannot override the built-in global PUBLIC function grant.
-- postgres is the sole application creator. Leave platform-owned defaults alone.
alter default privileges for role postgres revoke execute on functions from public;
alter default privileges for role postgres in schema public
  revoke all on functions from public, anon, authenticated, service_role;
alter default privileges for role postgres in schema public
  revoke all on tables from public, anon, authenticated, service_role;
alter default privileges for role postgres in schema public
  revoke all on sequences from public, anon, authenticated, service_role;

-- Fail closed on inherited access or an unreviewed overload. Leave extensions intact.
do $verify$
declare
  client text;
begin
  foreach client in array array['anon','authenticated'] loop
    if exists (select 1 from pg_class c where relnamespace='public'::regnamespace
      and relkind in ('r','p') and has_table_privilege(client,c.oid,
        'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) or
      exists (select 1 from pg_proc p where pronamespace='public'::regnamespace
        and not exists (select from pg_depend d where d.classid='pg_proc'::regclass
          and d.objid=p.oid and d.deptype='e')
        and has_function_privilege(client,p.oid,'EXECUTE')) then
      raise exception 'Unexpected effective application privilege for %', client;
    end if;
  end loop;
end
$verify$;
commit;
