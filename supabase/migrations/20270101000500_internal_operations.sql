-- Prepared locally for feature freeze; do not apply to hosted or production here.
alter table public.locations add column if not exists address text;
alter table public.locations add column if not exists hours text;
alter table public.locations add column if not exists phone text;
alter table public.locations add column if not exists pickup_available boolean not null default true;

create table if not exists public.employee_locations (
  user_id uuid not null references auth.users(id) on delete cascade,
  location_id uuid not null references public.locations(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (user_id, location_id)
);
create table if not exists public.employee_audit (
  id uuid primary key default gen_random_uuid(), actor_id uuid references auth.users(id) on delete set null,
  subject_id uuid references auth.users(id) on delete set null, action text not null, detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.loyalty_programs (
  id uuid primary key default gen_random_uuid(), name text not null, qualifying_purchases integer not null check (qualifying_purchases > 0),
  reward_description text not null, active boolean not null default false, updated_at timestamptz not null default now()
);
create table if not exists public.customer_loyalty (
  customer_id uuid primary key references public.customers(id) on delete cascade, program_id uuid not null references public.loyalty_programs(id),
  qualifying_count integer not null default 0 check (qualifying_count >= 0), rewards_available integer not null default 0 check (rewards_available >= 0), updated_at timestamptz not null default now()
);
create table if not exists public.loyalty_events (
  id uuid primary key default gen_random_uuid(), customer_id uuid not null references public.customers(id) on delete cascade,
  program_id uuid not null references public.loyalty_programs(id), order_id uuid references public.orders(id) on delete set null,
  event_type text not null check (event_type in ('accrual','redemption')), qualifying_units integer not null default 1,
  created_at timestamptz not null default now(), unique(customer_id, program_id, order_id, event_type)
);
create unique index if not exists loyalty_one_redemption_per_event_idx on public.loyalty_events(customer_id, program_id, event_type, created_at) where event_type = 'redemption';
alter table public.employee_locations enable row level security;
alter table public.employee_audit enable row level security;
alter table public.loyalty_programs enable row level security;
alter table public.customer_loyalty enable row level security;
alter table public.loyalty_events enable row level security;
revoke all on public.employee_locations, public.employee_audit, public.loyalty_programs, public.customer_loyalty, public.loyalty_events from anon, authenticated;
grant all on public.employee_locations, public.employee_audit, public.loyalty_programs, public.customer_loyalty, public.loyalty_events to service_role;

create or replace function public.accrue_loyalty_for_order(p_order_id uuid) returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_order orders%rowtype; v_program loyalty_programs%rowtype; v_state customer_loyalty%rowtype; v_new integer;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found or v_order.status <> 'completed' or v_order.customer_id is null then return jsonb_build_object('accrued', false); end if;
  select * into v_program from loyalty_programs where active = true order by updated_at desc limit 1;
  if not found then return jsonb_build_object('accrued', false); end if;
  insert into customer_loyalty(customer_id, program_id) values(v_order.customer_id, v_program.id) on conflict (customer_id) do nothing;
  insert into loyalty_events(customer_id, program_id, order_id, event_type) values(v_order.customer_id, v_program.id, p_order_id, 'accrual') on conflict do nothing;
  if not found then return jsonb_build_object('accrued', false, 'duplicate', true); end if;
  update customer_loyalty set rewards_available = rewards_available + case when qualifying_count + 1 >= v_program.qualifying_purchases then 1 else 0 end, qualifying_count = case when qualifying_count + 1 >= v_program.qualifying_purchases then 0 else qualifying_count + 1 end, updated_at = now() where customer_id = v_order.customer_id returning qualifying_count into v_new;
  return jsonb_build_object('accrued', true, 'progress', v_new);
end; $$;
grant execute on function public.accrue_loyalty_for_order(uuid) to service_role;

create or replace function public.reverse_loyalty_for_order(p_order_id uuid) returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_event loyalty_events%rowtype;
begin
  select * into v_event from loyalty_events where order_id = p_order_id and event_type = 'accrual' for update;
  if not found then return jsonb_build_object('reversed', false); end if;
  delete from loyalty_events where id = v_event.id;
  update customer_loyalty set qualifying_count = greatest(qualifying_count - 1, 0), rewards_available = greatest(rewards_available - 1, 0), updated_at = now() where customer_id = v_event.customer_id and program_id = v_event.program_id;
  return jsonb_build_object('reversed', true);
end; $$;
grant execute on function public.reverse_loyalty_for_order(uuid) to service_role;

create or replace function public.redeem_loyalty_reward(p_customer_id uuid) returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_state customer_loyalty%rowtype; v_program loyalty_programs%rowtype;
begin
  select * into v_state from customer_loyalty where customer_id = p_customer_id for update;
  if not found or v_state.rewards_available < 1 then raise exception 'No hay recompensas disponibles'; end if;
  select * into v_program from loyalty_programs where id = v_state.program_id;
  update customer_loyalty set rewards_available = rewards_available - 1, updated_at = now() where customer_id = p_customer_id;
  insert into loyalty_events(customer_id, program_id, event_type, qualifying_units) values(p_customer_id, v_program.id, 'redemption', 0);
  return jsonb_build_object('redeemed', true, 'reward', v_program.reward_description);
end; $$;
grant execute on function public.redeem_loyalty_reward(uuid) to service_role;
