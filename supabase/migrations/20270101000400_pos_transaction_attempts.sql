-- Prepared locally for feature freeze. Apply only through the approved migration process.
create table if not exists public.pos_transaction_attempts (
  id uuid primary key default gen_random_uuid(),
  idempotency_key text not null unique,
  location_id uuid not null references public.locations(id),
  customer_id uuid references public.customers(id),
  payment_method text not null check (payment_method in ('efectivo', 'tarjeta', 'transferencia')),
  cart jsonb not null,
  status text not null default 'pending' check (status in ('pending', 'completed', 'failed', 'reconciliation_required')),
  order_id uuid references public.orders(id),
  order_number bigint,
  total integer,
  failure_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists pos_transaction_attempts_location_created_idx on public.pos_transaction_attempts(location_id, created_at desc);
alter table public.pos_transaction_attempts enable row level security;
revoke all on public.pos_transaction_attempts from anon, authenticated;
grant all on public.pos_transaction_attempts to service_role;
