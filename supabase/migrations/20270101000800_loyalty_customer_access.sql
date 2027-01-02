-- Secure customer-facing loyalty access. Additive and local/disposable only.

alter table public.loyalty_programs
  add column if not exists qualifying_amount integer not null default 0,
  add column if not exists reward_product_id text;

create table if not exists public.loyalty_access_tokens (
  id uuid primary key default gen_random_uuid(),
  token_hash text not null unique,
  customer_id uuid not null references public.customers(id) on delete cascade,
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  expires_at timestamptz not null,
  last_used_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists loyalty_access_tokens_lookup_idx
  on public.loyalty_access_tokens (customer_id, brand_id, expires_at);

alter table public.loyalty_access_tokens enable row level security;
revoke all on public.loyalty_access_tokens from anon, authenticated;
grant all on public.loyalty_access_tokens to service_role;

create or replace function public.accrue_loyalty_for_order(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_order orders%rowtype; v_program loyalty_programs%rowtype; v_state customer_loyalty%rowtype; v_reward integer; v_progress integer;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found or v_order.status <> 'completed' or v_order.customer_id is null then return jsonb_build_object('accrued', false); end if;
  select * into v_program from loyalty_programs where active order by updated_at desc limit 1;
  if not found then return jsonb_build_object('accrued', false); end if;
  if v_program.qualifying_amount > 0 and v_order.total < v_program.qualifying_amount then return jsonb_build_object('accrued', false, 'reason', 'below_qualifying_amount'); end if;
  insert into customer_loyalty(customer_id, program_id) values(v_order.customer_id, v_program.id) on conflict (customer_id) do nothing;
  select * into v_state from customer_loyalty where customer_id = v_order.customer_id for update;
  if exists (select 1 from loyalty_events where order_id = p_order_id and event_type = 'accrual' and reversed_at is null) then return jsonb_build_object('accrued', false, 'duplicate', true); end if;
  v_reward := case when v_state.qualifying_count + 1 >= v_program.qualifying_purchases then 1 else 0 end;
  v_progress := case when v_reward = 1 then 0 else v_state.qualifying_count + 1 end;
  insert into loyalty_events(customer_id, program_id, order_id, event_type, reward_delta) values(v_order.customer_id, v_program.id, p_order_id, 'accrual', v_reward);
  update customer_loyalty set rewards_available = rewards_available + v_reward, qualifying_count = v_progress, updated_at = now() where customer_id = v_order.customer_id;
  return jsonb_build_object('accrued', true, 'progress', v_progress, 'rewardDelta', v_reward);
end; $$;
revoke all on function public.accrue_loyalty_for_order(uuid) from public, anon, authenticated;
grant execute on function public.accrue_loyalty_for_order(uuid) to service_role;

create or replace function public.redeem_loyalty_reward(p_customer_id uuid, p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_rewards integer; v_program_id uuid; v_program loyalty_programs%rowtype; v_event loyalty_events%rowtype;
begin
  if p_idempotency_key is null or length(p_idempotency_key) < 16 then raise exception 'invalid redemption key'; end if;
  select rewards_available, program_id into v_rewards, v_program_id from public.customer_loyalty where customer_id = p_customer_id for update;
  if v_program_id is null then raise exception 'No hay recompensas disponibles'; end if;
  select * into v_program from public.loyalty_programs where id = v_program_id;
  select * into v_event from public.loyalty_events where customer_id = p_customer_id and program_id = v_program_id and event_type = 'redemption' and redemption_key = p_idempotency_key;
  if found then return jsonb_build_object('redeemed', true, 'duplicate', true, 'reward', v_program.reward_description, 'rewardProductId', v_program.reward_product_id); end if;
  if coalesce(v_rewards, 0) < 1 then raise exception 'No hay recompensas disponibles'; end if;
  update customer_loyalty set rewards_available = rewards_available - 1, updated_at = now() where customer_id = p_customer_id;
  insert into loyalty_events(customer_id, program_id, event_type, qualifying_units, redemption_key) values(p_customer_id, v_program.id, 'redemption', 0, p_idempotency_key);
  return jsonb_build_object('redeemed', true, 'reward', v_program.reward_description, 'rewardProductId', v_program.reward_product_id);
end; $$;
revoke all on function public.redeem_loyalty_reward(uuid, text) from public, authenticated, anon;
grant execute on function public.redeem_loyalty_reward(uuid, text) to service_role;
