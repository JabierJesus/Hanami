-- Prepared provider-neutral physical terminal foundation.
-- Do not apply to hosted staging until TUU merchant activation, response
-- schema, callback/reconciliation contract and hardware are approved.

begin;

create table if not exists public.payment_terminals (
  id uuid primary key default gen_random_uuid(),
  provider text not null check (length(trim(provider)) between 1 and 50),
  provider_terminal_id text not null check (length(trim(provider_terminal_id)) between 1 and 160),
  merchant_reference text check (merchant_reference is null or length(trim(merchant_reference)) <= 160),
  location_id uuid not null references public.locations(id) on delete restrict,
  display_name text not null check (length(trim(display_name)) between 1 and 120),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (provider, provider_terminal_id)
);

create index if not exists payment_terminals_location_idx
  on public.payment_terminals(location_id, active);

alter table public.payment_terminals enable row level security;
revoke all on public.payment_terminals from public, anon, authenticated, service_role;
grant select on public.payment_terminals to service_role;

alter table public.orders
  add column if not exists payment_channel text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.orders'::regclass
      and conname='orders_payment_channel_check'
  ) then
    alter table public.orders add constraint orders_payment_channel_check
      check (payment_channel is null or payment_channel in
        ('cash','manual_external_card','manual_transfer','tuu_integrated_card'));
  end if;
end
$$;

create index if not exists orders_payment_channel_idx
  on public.orders(payment_channel, created_at);

alter table public.payments
  add column if not exists terminal_id uuid references public.payment_terminals(id) on delete restrict,
  add column if not exists terminal_provider text,
  add column if not exists terminal_provider_status text,
  add column if not exists terminal_transaction_reference text,
  add column if not exists terminal_idempotency_key text;

create unique index if not exists payments_terminal_idempotency_uq
  on public.payments(terminal_idempotency_key)
  where terminal_idempotency_key is not null;

create unique index if not exists payments_terminal_reference_uq
  on public.payments(terminal_provider, terminal_transaction_reference)
  where terminal_provider is not null and terminal_transaction_reference is not null;

create index if not exists payments_terminal_status_idx
  on public.payments(terminal_id, status, terminal_provider_status)
  where terminal_id is not null;

commit;
