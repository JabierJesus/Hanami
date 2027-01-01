-- Security remediation contracts. Prepared locally; do not apply to hosted or production here.
alter table public.pos_transaction_attempts
  add column if not exists actor_id uuid references auth.users(id) on delete set null,
  add column if not exists request_fingerprint text;
alter table public.orders add column if not exists tracking_token_hash text;
create unique index if not exists orders_tracking_token_hash_idx on public.orders(tracking_token_hash) where tracking_token_hash is not null;
grant update (tracking_token_hash) on public.orders to service_role;

create or replace function public.employee_can_access_location(p_user_id uuid, p_location_id uuid)
returns boolean language sql security definer set search_path = public, pg_catalog as $$
  select exists (select 1 from public.admin_users where user_id = p_user_id and active and role = 'admin')
    or exists (select 1 from public.admin_users au join public.employee_locations el on el.user_id = au.user_id
      join public.locations l on l.id = el.location_id and l.active where au.user_id = p_user_id and au.active and au.role = 'pos' and el.location_id = p_location_id);
$$;
revoke all on function public.employee_can_access_location(uuid, uuid) from public, anon, authenticated;
grant execute on function public.employee_can_access_location(uuid, uuid) to service_role;

create or replace function public.get_employee_memberships(p_user_ids uuid[])
returns table(user_id uuid, role text, active boolean, created_at timestamptz)
language sql security definer set search_path = public, pg_catalog as $$
  select user_id, role, active, created_at from public.admin_users where user_id = any(p_user_ids);
$$;
revoke all on function public.get_employee_memberships(uuid[]) from public, anon, authenticated;
grant execute on function public.get_employee_memberships(uuid[]) to service_role;

create or replace function public.create_employee_membership(p_actor_id uuid, p_subject_id uuid, p_role text, p_location_ids uuid[] default '{}')
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_ids uuid[] := coalesce(p_location_ids, '{}');
begin
  if not exists (select 1 from public.admin_users where user_id = p_actor_id and role = 'admin' and active) then raise exception 'not authorized'; end if;
  if p_role not in ('admin', 'pos') then raise exception 'invalid role'; end if;
  if p_role = 'pos' and cardinality(v_ids) = 0 then raise exception 'pos requires a location'; end if;
  if exists (select 1 from unnest(v_ids) x(id) left join public.locations l on l.id = x.id where l.id is null or not l.active) then raise exception 'invalid location assignment'; end if;
  insert into public.admin_users(user_id, role, active) values(p_subject_id, p_role, true)
    on conflict (user_id) do update set role = excluded.role, active = true;
  insert into public.employee_locations(user_id, location_id) select p_subject_id, location_id from unnest(v_ids) as locations(location_id) on conflict do nothing;
  insert into public.employee_audit(actor_id, subject_id, action, detail) values(p_actor_id, p_subject_id, 'created', jsonb_build_object('role', p_role, 'locationCount', cardinality(v_ids)));
  return jsonb_build_object('userId', p_subject_id, 'role', p_role, 'active', true);
end; $$;
revoke all on function public.create_employee_membership(uuid, uuid, text, uuid[]) from public, anon, authenticated;
grant execute on function public.create_employee_membership(uuid, uuid, text, uuid[]) to service_role;

create or replace function public.update_employee_membership(p_actor_id uuid, p_subject_id uuid, p_role text default null, p_active boolean default null, p_location_ids uuid[] default null)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_current public.admin_users%rowtype; v_admin_count integer; v_ids uuid[] := coalesce(p_location_ids, '{}');
begin
  if not exists (select 1 from public.admin_users where user_id = p_actor_id and role = 'admin' and active) then raise exception 'not authorized'; end if;
  if p_actor_id = p_subject_id and (p_role is not null or p_active is not null) then raise exception 'self mutation is not allowed'; end if;
  if p_role is not null and p_role not in ('admin', 'pos') then raise exception 'invalid role'; end if;
  if p_role = 'pos' and p_location_ids is not null and cardinality(v_ids) = 0 then raise exception 'pos requires a location'; end if;
  if p_role = 'pos' and p_location_ids is null and not exists (select 1 from public.employee_locations where user_id = p_subject_id) then raise exception 'pos requires a location'; end if;
  if p_location_ids is not null and exists (select 1 from unnest(v_ids) x(id) left join public.locations l on l.id = x.id where l.id is null or not l.active) then raise exception 'invalid location assignment'; end if;
  perform pg_advisory_xact_lock(hashtextextended('hanami:active-admin-membership', 0));
  select * into v_current from public.admin_users where user_id = p_subject_id for update;
  if not found then raise exception 'employee not found'; end if;
  if v_current.role = 'admin' and v_current.active and (p_role = 'pos' or p_active = false) then
    select count(*) into v_admin_count from public.admin_users where role = 'admin' and active;
    if v_admin_count <= 1 then raise exception 'final administrator required'; end if;
  end if;
  update public.admin_users set role = coalesce(p_role, role), active = coalesce(p_active, active) where user_id = p_subject_id;
  if p_location_ids is not null then
    delete from public.employee_locations where user_id = p_subject_id;
    insert into public.employee_locations(user_id, location_id) select p_subject_id, location_id from unnest(v_ids) as locations(location_id) on conflict do nothing;
  end if;
  insert into public.employee_audit(actor_id, subject_id, action, detail) values(p_actor_id, p_subject_id, 'updated', jsonb_build_object('role', p_role, 'active', p_active, 'locationIds', p_location_ids));
  return jsonb_build_object('success', true);
end; $$;
revoke all on function public.update_employee_membership(uuid, uuid, text, boolean, uuid[]) from public, anon, authenticated;
grant execute on function public.update_employee_membership(uuid, uuid, text, boolean, uuid[]) to service_role;

create or replace function public.create_pos_transaction(p_actor_id uuid, p_cart jsonb, p_payment_method text, p_location_id uuid, p_customer_id uuid, p_idempotency_key text, p_request_fingerprint text)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_attempt public.pos_transaction_attempts%rowtype; v_result jsonb;
begin
  if not public.employee_can_access_location(p_actor_id, p_location_id) then raise exception 'location not authorized'; end if;
  perform pg_advisory_xact_lock(hashtextextended('hanami:pos:' || p_idempotency_key, 0));
  select * into v_attempt from public.pos_transaction_attempts where idempotency_key = p_idempotency_key for update;
  if found then
    if v_attempt.actor_id is distinct from p_actor_id or v_attempt.location_id is distinct from p_location_id or v_attempt.request_fingerprint is distinct from p_request_fingerprint then raise exception 'idempotency key does not match transaction'; end if;
    if v_attempt.status = 'completed' then return jsonb_build_object('success', true, 'orderId', v_attempt.order_id, 'orderNumber', v_attempt.order_number, 'total', v_attempt.total, 'recovered', true); end if;
    if v_attempt.status in ('pending', 'reconciliation_required') then return jsonb_build_object('status', 'reconciliation_required'); end if;
  else
    insert into public.pos_transaction_attempts(actor_id, location_id, customer_id, payment_method, cart, status, idempotency_key, request_fingerprint)
      values(p_actor_id, p_location_id, p_customer_id, p_payment_method, p_cart, 'pending', p_idempotency_key, p_request_fingerprint);
  end if;
  begin
    v_result := public.create_pos_order(p_cart, p_payment_method, p_location_id, p_customer_id);
  exception when others then
    update public.pos_transaction_attempts set status = 'failed', failure_reason = 'POS order rejected', updated_at = now() where idempotency_key = p_idempotency_key;
    return jsonb_build_object('status', 'failed', 'errorCode', 'pos_order_rejected');
  end;
  update public.pos_transaction_attempts set status = 'completed', order_id = nullif(v_result->>'orderId', '')::uuid, order_number = nullif(v_result->>'orderNumber', '')::bigint, total = nullif(v_result->>'total', '')::integer, updated_at = now() where idempotency_key = p_idempotency_key;
  return v_result || jsonb_build_object('status', 'completed');
end; $$;
revoke all on function public.create_pos_transaction(uuid, jsonb, text, uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.create_pos_transaction(uuid, jsonb, text, uuid, uuid, text, text) to service_role;

alter table public.loyalty_events add column if not exists reward_delta integer not null default 0;
alter table public.loyalty_events add column if not exists reversed_at timestamptz;
alter table public.loyalty_events add column if not exists redemption_key text;
create unique index if not exists loyalty_redemption_key_idx on public.loyalty_events(customer_id, program_id, redemption_key) where event_type = 'redemption' and redemption_key is not null;

create or replace function public.accrue_loyalty_for_order(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_order orders%rowtype; v_program loyalty_programs%rowtype; v_state customer_loyalty%rowtype; v_reward integer; v_progress integer;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found or v_order.status <> 'completed' or v_order.customer_id is null then return jsonb_build_object('accrued', false); end if;
  select * into v_program from loyalty_programs where active order by updated_at desc limit 1;
  if not found then return jsonb_build_object('accrued', false); end if;
  insert into customer_loyalty(customer_id, program_id) values(v_order.customer_id, v_program.id) on conflict (customer_id) do nothing;
  select * into v_state from customer_loyalty where customer_id = v_order.customer_id for update;
  if exists (select 1 from loyalty_events where order_id = p_order_id and event_type = 'accrual' and reversed_at is null) then return jsonb_build_object('accrued', false, 'duplicate', true); end if;
  v_reward := case when v_state.qualifying_count + 1 >= v_program.qualifying_purchases then 1 else 0 end;
  v_progress := case when v_reward = 1 then 0 else v_state.qualifying_count + 1 end;
  insert into loyalty_events(customer_id, program_id, order_id, event_type, reward_delta) values(v_order.customer_id, v_program.id, p_order_id, 'accrual', v_reward);
  update customer_loyalty set rewards_available = rewards_available + v_reward, qualifying_count = v_progress, updated_at = now() where customer_id = v_order.customer_id;
  return jsonb_build_object('accrued', true, 'progress', v_progress, 'rewardDelta', v_reward);
end; $$;
grant execute on function public.accrue_loyalty_for_order(uuid) to service_role;

create or replace function public.reverse_loyalty_for_order(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_event loyalty_events%rowtype; v_program loyalty_programs%rowtype;
begin
  select * into v_event from loyalty_events where order_id = p_order_id and event_type = 'accrual' for update;
  if not found or v_event.reversed_at is not null then return jsonb_build_object('reversed', false, 'duplicate', found); end if;
  select * into v_program from loyalty_programs where id = v_event.program_id;
  update loyalty_events set reversed_at = now() where id = v_event.id;
  update customer_loyalty set qualifying_count = case when v_event.reward_delta > 0 then greatest(v_program.qualifying_purchases - 1, 0) else greatest(qualifying_count - 1, 0) end, rewards_available = greatest(rewards_available - v_event.reward_delta, 0), updated_at = now() where customer_id = v_event.customer_id and program_id = v_event.program_id;
  return jsonb_build_object('reversed', true, 'rewardDelta', v_event.reward_delta);
end; $$;
grant execute on function public.reverse_loyalty_for_order(uuid) to service_role;

drop function if exists public.redeem_loyalty_reward(uuid);
create or replace function public.redeem_loyalty_reward(p_customer_id uuid, p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_state customer_loyalty%rowtype; v_program loyalty_programs%rowtype; v_event loyalty_events%rowtype;
begin
  if p_idempotency_key is null or length(p_idempotency_key) < 16 then raise exception 'invalid redemption key'; end if;
  select * into v_state from customer_loyalty where customer_id = p_customer_id for update;
  if not found or v_state.rewards_available < 1 then raise exception 'No hay recompensas disponibles'; end if;
  select * into v_program from loyalty_programs where id = v_state.program_id;
  select * into v_event from loyalty_events where customer_id = p_customer_id and program_id = v_state.program_id and event_type = 'redemption' and redemption_key = p_idempotency_key;
  if found then return jsonb_build_object('redeemed', true, 'duplicate', true, 'reward', v_program.reward_description); end if;
  update customer_loyalty set rewards_available = rewards_available - 1, updated_at = now() where customer_id = p_customer_id;
  insert into loyalty_events(customer_id, program_id, event_type, qualifying_units, redemption_key) values(p_customer_id, v_program.id, 'redemption', 0, p_idempotency_key);
  return jsonb_build_object('redeemed', true, 'reward', v_program.reward_description);
end; $$;
revoke all on function public.accrue_loyalty_for_order(uuid), public.reverse_loyalty_for_order(uuid), public.redeem_loyalty_reward(uuid, text) from public, anon, authenticated;
grant execute on function public.accrue_loyalty_for_order(uuid), public.reverse_loyalty_for_order(uuid), public.redeem_loyalty_reward(uuid, text) to service_role;
revoke all on function public.redeem_loyalty_reward(uuid, text) from public, anon, authenticated;
grant execute on function public.redeem_loyalty_reward(uuid, text) to service_role;
