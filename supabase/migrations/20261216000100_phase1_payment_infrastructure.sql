-- Hanami / Klap Phase 1 database infrastructure
-- Canonical hosted-staging migration. Apply only after the baseline and RBAC
-- parity assertion, against an empty disposable/staging orders table.
-- No Klap-specific request fields, headers, webhook fields or provider statuses
-- are defined here. All statuses are Hanami-internal.
--
-- Prerequisite: HANAMI_DEVELOPMENT_CLEANUP.sql has been completed. This
-- migration refuses to run while old development orders remain.
--
-- Application compatibility:
--   * online API calls the 11-argument create_online_order overload and passes
--     p_idempotency_key and p_request_fingerprint;
--   * POS keeps the existing 3/4-argument signatures and supports efectivo,
--     tarjeta and transferencia;
--   * online checkout remains disabled until the Klap adapter is implemented.

begin;

do $preflight$
begin
  if exists (select 1 from public.orders) then
    raise exception 'Phase 1 requires an empty orders table after development cleanup';
  end if;
end
$preflight$;

-- ---------------------------------------------------------------------------
-- Preserve original RPC definitions and ACLs for guarded rollback.
-- ---------------------------------------------------------------------------
create table if not exists public.hanami_phase1_rpc_backup (
  signature text primary key,
  definition text not null,
  acl aclitem[]
);

insert into public.hanami_phase1_rpc_backup(signature, definition, acl)
select format('public.%s',replace(p.oid::regprocedure::text,' ','')),
       pg_get_functiondef(p.oid), p.proacl
from pg_proc p
join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public'
  and (
    (p.proname='create_online_order'
      and replace(p.oid::regprocedure::text,' ','')=
        'create_online_order(jsonb,integer,text,uuid,uuid,text,text,text)')
    or (p.proname='create_pos_order'
      and replace(p.oid::regprocedure::text,' ','') in
        ('create_pos_order(jsonb,text,uuid,uuid)',
         'create_pos_order(jsonb,text,uuid)'))
    or (p.proname='cancel_order'
      and replace(p.oid::regprocedure::text,' ','')='cancel_order(uuid)')
  )
on conflict (signature) do nothing;

do $backup_assert$
declare captured integer;
begin
  select count(*) into captured from public.hanami_phase1_rpc_backup
  where signature in (
    'public.create_online_order(jsonb,integer,text,uuid,uuid,text,text,text)',
    'public.create_pos_order(jsonb,text,uuid,uuid)',
    'public.create_pos_order(jsonb,text,uuid)',
    'public.cancel_order(uuid)'
  );
  if captured <> 4 then
    raise exception 'Expected all four original RPC definitions to be captured; found %',captured;
  end if;
end
$backup_assert$;

alter table public.hanami_phase1_rpc_backup enable row level security;
revoke all on public.hanami_phase1_rpc_backup from public,anon,authenticated,service_role;

-- ---------------------------------------------------------------------------
-- Orders: fulfillment state remains status; payment/reservation are separate.
-- ---------------------------------------------------------------------------
alter table public.orders
  add column if not exists order_channel text,
  add column if not exists payment_status text,
  add column if not exists payment_approved_at timestamptz,
  add column if not exists payment_expires_at timestamptz,
  add column if not exists reservation_status text,
  add column if not exists reservation_expires_at timestamptz,
  add column if not exists reservation_committed_at timestamptz,
  add column if not exists reservation_released_at timestamptz,
  add column if not exists online_idempotency_key text;

alter table public.orders
  alter column order_channel set not null,
  alter column payment_status set not null,
  alter column reservation_status set not null;

do $constraints$
begin
  if not exists (select 1 from pg_constraint where conname='orders_order_channel_check') then
    alter table public.orders add constraint orders_order_channel_check
      check (order_channel in ('online','pos'));
  end if;
  if not exists (select 1 from pg_constraint where conname='orders_payment_status_check') then
    alter table public.orders add constraint orders_payment_status_check
      check (payment_status in
        ('not_required','pending','approved','rejected','expired','cancelled','unknown',
         'refunded','late_approved'));
  end if;
  if not exists (select 1 from pg_constraint where conname='orders_reservation_status_check') then
    alter table public.orders add constraint orders_reservation_status_check
      check (reservation_status in ('reserved','committed','released','not_required'));
  end if;
  if not exists (select 1 from pg_constraint where conname='orders_approved_timestamp_check') then
    alter table public.orders add constraint orders_approved_timestamp_check
      check (payment_status not in ('approved','late_approved')
             or payment_approved_at is not null);
  end if;
  if not exists (select 1 from pg_constraint where conname='orders_zero_total_payment_check') then
    alter table public.orders add constraint orders_zero_total_payment_check
      check (
        order_channel <> 'online'
        or payment_status <> 'not_required'
        or total = 0
      );
  end if;
  if not exists (select 1 from pg_constraint where conname='orders_online_payment_required_check') then
    alter table public.orders add constraint orders_online_payment_required_check
      check (
        order_channel <> 'online'
        or total = 0
        or payment_status <> 'not_required'
      );
  end if;
end
$constraints$;

create unique index if not exists orders_online_idempotency_key_uq
  on public.orders(online_idempotency_key)
  where online_idempotency_key is not null;

create index if not exists orders_payment_fulfillment_idx
  on public.orders(order_channel,payment_status,status);

create index if not exists orders_reservation_expiration_idx
  on public.orders(reservation_status,reservation_expires_at)
  where reservation_status='reserved';

-- ---------------------------------------------------------------------------
-- Order creation idempotency.
-- ---------------------------------------------------------------------------
create table if not exists public.order_idempotency (
  idempotency_key text primary key,
  request_fingerprint text not null,
  order_id uuid unique references public.orders(id) on delete set null,
  state text not null default 'claimed'
    check (state in ('claimed','completed','failed')),
  created_at timestamptz not null default now(),
  completed_at timestamptz
);

create index if not exists order_idempotency_order_idx
  on public.order_idempotency(order_id);

alter table public.order_idempotency enable row level security;
revoke all on public.order_idempotency from public,anon,authenticated,service_role;

-- ---------------------------------------------------------------------------
-- Payment attempts and generic event ledger.
-- ---------------------------------------------------------------------------
create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  attempt_number integer not null check (attempt_number > 0),
  idempotency_key text not null,
  amount integer not null check (amount >= 0),
  status text not null default 'pending'
    check (status in
      ('pending','approved','rejected','expired','cancelled','unknown',
       'not_required','late_approved','refunded')),
  provider_reference text,
  expires_at timestamptz,
  approved_at timestamptz,
  cancelled_at timestamptz,
  rejected_at timestamptz,
  rejection_reason text,
  unknown_at timestamptz,
  unknown_reason text,
  requires_reconciliation boolean not null default false,
  reconciliation_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint payments_approved_timestamp_check
    check (status not in ('approved','late_approved') or approved_at is not null),
  constraint payments_not_required_amount_check
    check (status <> 'not_required' or amount=0),
  constraint payments_expiry_check
    check (expires_at is null or expires_at > created_at)
);

create unique index if not exists payments_order_attempt_uq
  on public.payments(order_id,attempt_number);

create unique index if not exists payments_idempotency_key_uq
  on public.payments(idempotency_key);

-- A provider reference is evidence, not a fulfillment key. Different payment
-- attempts may carry independently verified charges and must remain visible
-- for reconciliation; event_key/idempotency_key provide replay protection.
drop index if exists public.payments_provider_reference_uq;
create index if not exists payments_provider_reference_idx
  on public.payments(provider_reference)
  where provider_reference is not null;

create unique index if not exists payments_one_pending_per_order_uq
  on public.payments(order_id)
  where status='pending';

create unique index if not exists payments_one_verified_approval_per_order_uq
  on public.payments(order_id)
  where status='approved';

create index if not exists payments_order_status_idx
  on public.payments(order_id,status,expires_at);

alter table public.payments enable row level security;
revoke all on public.payments from public,anon,authenticated,service_role;

create table if not exists public.payment_events (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid references public.payments(id) on delete set null,
  event_key text not null unique,
  payload_fingerprint text,
  event_type text not null,
  processing_status text not null default 'received'
    check (processing_status in ('received','applied','ignored','needs_reconciliation')),
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  reconciliation_reason text,
  metadata jsonb not null default '{}'::jsonb
);

create index if not exists payment_events_payment_idx
  on public.payment_events(payment_id,received_at);

alter table public.payment_events enable row level security;
revoke all on public.payment_events from public,anon,authenticated,service_role;

-- ---------------------------------------------------------------------------
-- Locking and reservation helpers.
-- Lock order: order -> payment -> promotion -> inventory.
-- ---------------------------------------------------------------------------
create or replace function public.touch_payment_updated_at()
returns trigger
language plpgsql
set search_path=public,pg_catalog
as $function$
begin
  new.updated_at=now();
  return new;
end
$function$;

drop trigger if exists payments_touch_updated_at on public.payments;
create trigger payments_touch_updated_at
before update on public.payments
for each row execute function public.touch_payment_updated_at();

create or replace function public._release_order_reservation(
  p_order_id uuid,
  p_reason text,
  p_allow_committed boolean
)
returns boolean
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  o public.orders%rowtype;
  item record;
  redemption public.promotion_redemptions%rowtype;
begin
  select * into o from public.orders where id=p_order_id for update;
  if not found then raise exception 'order not found'; end if;

  if o.reservation_status='released' or o.reservation_status='not_required' then
    return false;
  end if;

  if o.reservation_status='committed' and not p_allow_committed then
    raise exception 'committed reservation requires explicit compensation workflow';
  end if;

  if o.reservation_status='reserved'
     and (o.payment_status in ('approved','late_approved')
          or o.status in ('preparing','ready','completed'))
     and not p_allow_committed then
    raise exception 'paid or fulfilled reservation requires compensation workflow';
  end if;

  if o.reservation_status='committed' and p_allow_committed
     and (p_reason is null or length(trim(p_reason))=0) then
    raise exception 'compensation reason is required';
  end if;

  -- Mark first inside the same transaction. Any later failure rolls this back.
  update public.orders
  set reservation_status='released', reservation_released_at=now()
  where id=p_order_id
    and reservation_status in ('reserved','committed');

  -- Lock the promotion before inventory, consistently with order creation.
  if o.promotion_id is not null then
    perform 1 from public.promotions where id=o.promotion_id for update;
  end if;

  for item in
    select product_id,quantity from public.order_items
    where order_id=p_order_id
    order by product_id
  loop
    perform 1 from public.inventory
    where product_id=item.product_id and location_id=o.location_id
    for update;
    if not found then raise exception 'inventory row missing for release'; end if;

    update public.inventory
    set stock=stock+item.quantity,updated_at=now()
    where product_id=item.product_id and location_id=o.location_id;

    insert into public.inventory_movements(
      product_id,location_id,quantity_change,reason)
    values(item.product_id,o.location_id,item.quantity,p_reason);
  end loop;

  if o.promotion_id is not null then
    delete from public.promotion_redemptions
    where order_id=p_order_id
    returning * into redemption;
    if found then
      update public.promotions
      set usage_count=greatest(usage_count-1,0)
      where id=o.promotion_id;
    end if;
  end if;

  return true;
end
$function$;

create or replace function public.release_order_reservations(
  p_order_id uuid,p_reason text
)
returns boolean
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where id=p_order_id for update;
  if not found then raise exception 'order not found'; end if;
  if o.payment_status in ('approved','late_approved')
     or o.status in ('preparing','ready','completed')
     or o.reservation_status='committed' then
    raise exception 'explicit compensation workflow is required';
  end if;
  return public._release_order_reservation(p_order_id,p_reason,false);
end
$function$;

create or replace function public.compensate_committed_reservation(
  p_order_id uuid,p_reason text
)
returns boolean
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare o public.orders%rowtype;
begin
  if p_reason is null or length(trim(p_reason))=0 then
    raise exception 'compensation reason is required';
  end if;
  select * into o from public.orders where id=p_order_id for update;
  if not found then raise exception 'order not found'; end if;
  if o.reservation_status<>'committed'
     and o.payment_status not in ('approved','late_approved')
     and o.status not in ('preparing','ready','completed') then
    raise exception 'compensation requires a paid or fulfilled order';
  end if;
  return public._release_order_reservation(p_order_id,p_reason,true);
end
$function$;

create or replace function public.commit_order_reservation(p_order_id uuid)
returns boolean
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where id=p_order_id for update;
  if not found then raise exception 'order not found'; end if;
  if o.reservation_status='committed' then return false; end if;
  if o.reservation_status<>'reserved' then
    raise exception 'reservation is not available for commit';
  end if;
  if o.order_channel='online'
     and o.payment_status not in ('approved','not_required') then
    raise exception 'online payment is not approved';
  end if;
  update public.orders
  set reservation_status='committed',reservation_committed_at=now()
  where id=p_order_id and reservation_status='reserved';
  return true;
end
$function$;

-- ---------------------------------------------------------------------------
-- Fulfillment gate. It commits a reservation when preparation begins.
-- ---------------------------------------------------------------------------
create or replace function public.prevent_unpaid_online_fulfillment()
returns trigger
language plpgsql
set search_path=public,pg_catalog
as $function$
begin
  if new.order_channel='online'
     and new.status in ('preparing','ready','completed')
     and new.payment_status not in ('approved','not_required') then
    raise exception 'online order cannot enter fulfillment before payment approval';
  end if;

  if new.order_channel='online'
     and new.status in ('preparing','ready','completed')
     and new.reservation_status not in ('reserved','committed') then
    raise exception 'online order cannot enter fulfillment without inventory reservation';
  end if;

  if new.order_channel='online'
     and new.status in ('preparing','ready','completed')
     and new.reservation_status='reserved'
     and (new.reservation_expires_at is null or new.reservation_expires_at<=now()) then
    raise exception 'online order reservation is no longer valid';
  end if;

  if new.order_channel='online'
     and new.status in ('preparing','ready','completed')
     and new.reservation_status='reserved' then
    new.reservation_status:='committed';
    new.reservation_committed_at:=coalesce(new.reservation_committed_at,now());
  end if;

  return new;
end
$function$;

drop trigger if exists orders_prevent_unpaid_fulfillment on public.orders;
create trigger orders_prevent_unpaid_fulfillment
before insert or update of status,order_channel,payment_status,reservation_status
on public.orders
for each row execute function public.prevent_unpaid_online_fulfillment();

-- ---------------------------------------------------------------------------
-- Idempotency and payment transitions.
-- ---------------------------------------------------------------------------
create or replace function public.claim_online_order_idempotency(
  p_idempotency_key text,p_request_fingerprint text
)
returns table(claimed boolean,existing_order_id uuid,state text)
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare v public.order_idempotency%rowtype;
begin
  if p_idempotency_key is null or length(trim(p_idempotency_key))<16
     or length(p_idempotency_key)>200 then raise exception 'invalid idempotency key'; end if;
  if p_request_fingerprint is null or length(p_request_fingerprint)=0 then
    raise exception 'missing request fingerprint';
  end if;
  insert into public.order_idempotency(idempotency_key,request_fingerprint)
  values(p_idempotency_key,p_request_fingerprint)
  on conflict(idempotency_key) do nothing;
  select * into v from public.order_idempotency
  where idempotency_key=p_idempotency_key for update;
  if v.request_fingerprint<>p_request_fingerprint then
    raise exception 'idempotency key reused for a different request';
  end if;
  return query select v.state='claimed' and v.order_id is null,v.order_id,v.state;
end
$function$;

create or replace function public.create_payment_attempt(
  p_order_id uuid,p_idempotency_key text,p_expires_at timestamptz default null
)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  o public.orders%rowtype;
  p public.payments%rowtype;
  expiry timestamptz;
  attempt integer;
begin
  select * into o from public.orders where id=p_order_id for update;
  if not found then raise exception 'order not found'; end if;
  if o.order_channel<>'online' or o.status<>'pending' then
    raise exception 'order is not payable';
  end if;
  if o.payment_status='unknown'
     or exists(select 1 from public.payments
               where order_id=o.id and status='unknown') then
    raise exception 'payment outcome is unknown; provider verification or reconciliation is required before retry';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key))<16 then
    raise exception 'invalid payment idempotency key';
  end if;

  select * into p from public.payments
  where idempotency_key=p_idempotency_key for update;
  if found then
    if p.order_id<>p_order_id then raise exception 'payment key reused'; end if;
    return p;
  end if;

  if exists(select 1 from public.payments
            where order_id=o.id and status in ('approved','late_approved')) then
    raise exception 'order already has a verified payment approval';
  end if;

  if o.reservation_status<>'reserved'
     or o.reservation_expires_at is null
     or o.reservation_expires_at<=now() then
    raise exception 'order reservation is not available';
  end if;

  if o.total=0 then
    if o.payment_status<>'not_required' then
      raise exception 'zero-total order must be not_required';
    end if;
    select * into p from public.payments
    where order_id=o.id and status='not_required' for update;
    if found then return p; end if;
    select coalesce(max(attempt_number)+1,1) into attempt
    from public.payments where order_id=o.id;
    insert into public.payments(order_id,attempt_number,idempotency_key,amount,status)
    values(o.id,attempt,p_idempotency_key,0,'not_required')
    returning * into p;
    return p;
  end if;

  expiry:=coalesce(p_expires_at,o.payment_expires_at,o.reservation_expires_at);
  if expiry<=now() or expiry>o.reservation_expires_at then
    raise exception 'invalid payment expiration';
  end if;

  select coalesce(max(attempt_number)+1,1) into attempt
  from public.payments where order_id=o.id;
  insert into public.payments(
    order_id,attempt_number,idempotency_key,amount,expires_at)
  values(o.id,attempt,p_idempotency_key,o.total,expiry)
  returning * into p;

  update public.orders
  set payment_status='pending',payment_expires_at=expiry
  where id=o.id;
  return p;
end
$function$;

-- Provider order identifiers are stored before any webhook can arrive. The
-- provider reference is only a lookup aid until approve_payment verifies the
-- amount and applies the authoritative transition.
create or replace function public.set_payment_provider_reference(
  p_payment_id uuid,p_provider_reference text
)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare p public.payments%rowtype;
begin
  if p_provider_reference is null or length(trim(p_provider_reference))=0 then
    raise exception 'provider reference is required';
  end if;
  update public.payments
  set provider_reference=trim(p_provider_reference)
  where id=p_payment_id and status in ('pending','unknown')
  returning * into p;
  if not found then raise exception 'payment attempt not found or not mutable'; end if;
  return p;
end
$function$;

create or replace function public.get_payment_for_provider_reference(
  p_order_id uuid,p_provider_reference text
)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare p public.payments%rowtype;
begin
  select * into p from public.payments
  where order_id=p_order_id and provider_reference=p_provider_reference
  order by created_at desc limit 1;
  if not found then raise exception 'payment attempt not found'; end if;
  return p;
end
$function$;

create or replace function public.mark_payment_unknown(
  p_payment_id uuid,p_reason text
)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  p public.payments%rowtype;
  o public.orders%rowtype;
begin
  if p_reason is null or length(trim(p_reason))=0 then
    raise exception 'unknown payment outcome reason is required';
  end if;
  select ord_row.* into o from public.orders ord_row
  join public.payments pay_row on pay_row.order_id=ord_row.id
  where pay_row.id=p_payment_id for update of ord_row;
  if not found then raise exception 'payment not found'; end if;
  select * into p from public.payments where id=p_payment_id for update;
  if p.status='unknown' then return p; end if;
  if p.status<>'pending' then
    raise exception 'only pending payments can become unknown';
  end if;
  update public.payments
  set status='unknown',unknown_at=now(),unknown_reason=trim(p_reason),
      requires_reconciliation=true,
      reconciliation_reason='provider_outcome_unknown'
  where id=p.id returning * into p;
  update public.orders
  set payment_status='unknown'
  where id=o.id and payment_status='pending';
  return p;
end
$function$;

create or replace function public.record_payment_event(
  p_event_key text,p_event_type text,p_payload_fingerprint text default null,
  p_payment_id uuid default null,p_metadata jsonb default '{}'::jsonb
)
returns public.payment_events
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare e public.payment_events%rowtype;
begin
  if p_event_key is null or length(trim(p_event_key))=0 then
    raise exception 'payment event key is required';
  end if;
  if p_event_type is null or length(trim(p_event_type))=0 then
    raise exception 'payment event type is required';
  end if;
  if p_payment_id is not null
     and not exists(select 1 from public.payments where id=p_payment_id) then
    raise exception 'payment event references an unknown payment';
  end if;
  insert into public.payment_events(
    payment_id,event_key,event_type,payload_fingerprint,metadata)
  values(p_payment_id,p_event_key,p_event_type,p_payload_fingerprint,coalesce(p_metadata,'{}'::jsonb))
  on conflict(event_key) do nothing;
  select * into e from public.payment_events
  where event_key=p_event_key for update;

  if e.payment_id is distinct from p_payment_id
     or e.event_type is distinct from p_event_type
     or e.payload_fingerprint is distinct from p_payload_fingerprint then
    update public.payment_events
    set processing_status='needs_reconciliation',
        processed_at=now(),
        reconciliation_reason='event_key_reused_with_different_payment_type_or_payload'
    where id=e.id
    returning * into e;
  end if;
  return e;
end
$function$;

create or replace function public.transition_payment_event(
  p_event_key text,p_processing_status text,p_reconciliation_reason text default null
)
returns public.payment_events
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare e public.payment_events%rowtype;
begin
  select * into e from public.payment_events
  where event_key=p_event_key for update;
  if not found then raise exception 'payment event not found'; end if;
  if p_processing_status not in ('received','applied','ignored','needs_reconciliation') then
    raise exception 'invalid payment event processing status';
  end if;
  if e.processing_status=p_processing_status then
    return e;
  end if;
  if e.processing_status='needs_reconciliation'
     and p_processing_status<>'needs_reconciliation' then
    return e;
  end if;
  if e.processing_status in ('applied','ignored')
     and p_processing_status not in ('needs_reconciliation') then
    return e;
  end if;
  update public.payment_events
  set processing_status=p_processing_status,
      processed_at=case when p_processing_status='received' then null else now() end,
      reconciliation_reason=case
        when p_processing_status='needs_reconciliation'
          then coalesce(nullif(trim(p_reconciliation_reason),''),'manual_reconciliation_required')
        else reconciliation_reason
      end
  where id=e.id
  returning * into e;
  return e;
end
$function$;

create or replace function public.approve_payment(
  p_payment_id uuid,p_provider_reference text,p_verified_amount integer,
  p_approved_at timestamptz default now()
)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  p public.payments%rowtype;
  o public.orders%rowtype;
  approval_time timestamptz:=coalesce(p_approved_at,now());
begin
  select ord_row.* into o from public.orders ord_row
  join public.payments pay_row on pay_row.order_id=ord_row.id
  where pay_row.id=p_payment_id for update of ord_row;
  if not found then raise exception 'payment not found'; end if;
  select * into p from public.payments where id=p_payment_id for update;

  -- Amount is checked before every transition, including late approvals. A
  -- provider callback with a mismatched amount is never persisted as paid or
  -- as a reconciliation item.
  if p.amount is distinct from p_verified_amount then
    raise exception 'verified amount does not match order amount';
  end if;

  if p.status in ('approved','late_approved') then
    if p.provider_reference is distinct from p_provider_reference
       or p.amount is distinct from p_verified_amount then
      raise exception 'verified payment conflict';
    end if;
    return p;
  end if;

  if p.status='unknown' then
    -- An unknown result is not a rejection and cannot be retried blindly.
    -- If provider verification arrives while the order and reservation are
    -- still fulfillable, complete the ordinary approval transition. The
    -- late_approved state is reserved for terminal/non-fulfillable outcomes.
    if o.order_channel='online'
       and o.status='pending'
       and o.reservation_status='reserved'
       and o.reservation_expires_at>now()
       and o.payment_status='unknown' then
      update public.payments
      set status='approved',provider_reference=p_provider_reference,
          approved_at=approval_time,requires_reconciliation=false,
          reconciliation_reason='provider_verified_after_unknown'
      where id=p.id returning * into p;
      update public.orders
      set payment_status='approved',payment_approved_at=approval_time
      where id=o.id and payment_status='unknown';
    else
      update public.payments
      set status='late_approved',provider_reference=p_provider_reference,
          approved_at=approval_time,requires_reconciliation=true,
          reconciliation_reason='provider_verified_after_unknown_non_fulfillable'
      where id=p.id returning * into p;
    end if;
    return p;
  end if;

  if p.status in ('expired','cancelled','rejected') then
    update public.payments
    set status='late_approved',provider_reference=p_provider_reference,
        approved_at=approval_time,requires_reconciliation=true,
        reconciliation_reason='verified_approval_after_terminal_payment_state'
    where id=p.id returning * into p;
    return p;
  end if;
  if p.status<>'pending' then return p; end if;

  if o.order_channel<>'online'
     or o.status<>'pending'
     or o.reservation_status<>'reserved'
     or o.payment_status<>'pending'
     or p.expires_at is null then
    update public.payments
    set status='late_approved',provider_reference=p_provider_reference,
        approved_at=approval_time,requires_reconciliation=true,
        reconciliation_reason='order_not_payable_at_approval'
    where id=p.id returning * into p;
    return p;
  end if;

  if p.expires_at<=now() or o.reservation_expires_at<=now() then
    update public.payments
    set status='late_approved',provider_reference=p_provider_reference,
        approved_at=approval_time,requires_reconciliation=true,
        reconciliation_reason='late_approval_after_expiration'
    where id=p.id returning * into p;
    update public.orders
    set payment_status='expired'
    where id=o.id and payment_status='pending';
    -- The order-level reservation must be released in the same transaction as
    -- the late-approval classification. The helper is idempotent and locks
    -- the order before promotion/inventory rows.
    perform public.release_order_reservations(o.id,'late_payment_approval_after_expiration');
    return p;
  end if;

  if exists(select 1 from public.payments
            where order_id=o.id and status in ('approved','late_approved')
              and id<>p.id) then
    -- Preserve this independently verified charge as financial evidence, but
    -- never grant a second fulfillment approval for the order.
    update public.payments
    set status='late_approved',provider_reference=p_provider_reference,
        approved_at=approval_time,requires_reconciliation=true,
        reconciliation_reason='duplicate_verified_charge_after_order_approval'
    where id=p.id returning * into p;
    return p;
  end if;

  update public.payments
  set status='approved',provider_reference=p_provider_reference,
      approved_at=approval_time
  where id=p.id returning * into p;

  update public.orders
  set payment_status='approved',payment_approved_at=p.approved_at
  where id=o.id and payment_status='pending';
  return p;
end
$function$;

-- Financial refund state is deliberately separate from order cancellation and
-- inventory compensation. This records a verified refund without restoring
-- food stock; any stock compensation requires its own authorized workflow.
create or replace function public.record_payment_refund(
  p_payment_id uuid,p_reason text
)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare p public.payments%rowtype; o public.orders%rowtype;
begin
  if p_reason is null or length(trim(p_reason))=0 then
    raise exception 'refund reason is required';
  end if;
  select ord_row.* into o from public.orders ord_row
  join public.payments pay on pay.order_id=ord_row.id
  where pay.id=p_payment_id for update of ord_row;
  if not found then raise exception 'payment not found'; end if;
  select * into p from public.payments where id=p_payment_id for update;
  if p.status='refunded' then return p; end if;
  if p.status not in ('approved','late_approved') then
    raise exception 'only verified payments can be refunded';
  end if;
  update public.payments
  set status='refunded',requires_reconciliation=false,
      reconciliation_reason=p_reason
  where id=p.id returning * into p;
  update public.orders
  set payment_status='refunded'
  where id=o.id and payment_status in ('approved','late_approved');
  return p;
end
$function$;

create or replace function public.reject_payment(
  p_payment_id uuid,p_reason text
)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare p public.payments%rowtype; o public.orders%rowtype;
begin
  select ord_row.* into o from public.orders ord_row
  join public.payments pay_row on pay_row.order_id=ord_row.id
  where pay_row.id=p_payment_id for update of ord_row;
  if not found then raise exception 'payment not found'; end if;
  select * into p from public.payments where id=p_payment_id for update;
  if p.status in ('rejected','expired','cancelled') then return p; end if;
  if p.status='unknown' then
    update public.payments
    set status='rejected',rejected_at=now(),
        rejection_reason=trim(p_reason),requires_reconciliation=false,
        reconciliation_reason='provider_verified_rejection'
    where id=p.id returning * into p;
    update public.orders
    set payment_status='rejected'
    where id=o.id and payment_status='unknown';
    return p;
  end if;
  if p.status<>'pending' then raise exception 'payment is not rejectable'; end if;
  update public.payments
  set status='rejected',rejected_at=now(),rejection_reason=coalesce(nullif(trim(p_reason),''),
    'payment_rejected')
  where id=p.id returning * into p;
  update public.orders set payment_status='rejected'
  where id=o.id and payment_status='pending';
  -- Reservation remains reserved so a safe retry can create another attempt.
  return p;
end
$function$;

create or replace function public.expire_payment(p_payment_id uuid)
returns public.payments
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare p public.payments%rowtype; o public.orders%rowtype;
begin
  select ord_row.* into o from public.orders ord_row
  join public.payments pay_row on pay_row.order_id=ord_row.id
  where pay_row.id=p_payment_id for update of ord_row;
  if not found then raise exception 'payment not found'; end if;
  select * into p from public.payments where id=p_payment_id for update;
  if p.status<>'pending' then return p; end if;
  if p.expires_at is null or p.expires_at>now() then raise exception 'not expired'; end if;
  update public.payments set status='expired' where id=p.id returning * into p;
  update public.orders set payment_status='expired'
  where id=o.id and payment_status='pending';
  perform public.release_order_reservations(o.id,'payment_expired');
  return p;
end
$function$;

create or replace function public.expire_order_reservations()
returns integer
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare v_order_id uuid; expired_count integer:=0; payment_row record;
begin
  for v_order_id in
    select id from public.orders
    where order_channel='online' and status='pending'
      and reservation_status='reserved'
      and reservation_expires_at<=now()
      and payment_status in ('pending','rejected','not_required')
    for update skip locked
  loop
    for payment_row in select pay.id from public.payments pay
      where pay.order_id=v_order_id and pay.status='pending'
    loop
      perform public.expire_payment(payment_row.id);
    end loop;
    if exists(select 1 from public.orders
              where id=v_order_id and reservation_status='reserved') then
      update public.orders
      set payment_status=case when payment_status='not_required' then payment_status else 'expired' end,
          status='cancelled'
      where id=v_order_id and status='pending';
      perform public.release_order_reservations(v_order_id,'reservation_expired');
    end if;
    expired_count:=expired_count+1;
  end loop;
  return expired_count;
end
$function$;

-- Worker operations and zero-total lifecycle:
--   * The application scheduler or Supabase pg_cron (only if enabled by the
--     operator) should invoke expire_order_reservations() once per minute as
--     service_role. Do not expose the function to PostgREST.
--   * Monitor returned counts, orders remaining past reservation_expires_at,
--     and payment_events with processing_status='needs_reconciliation'.
--   * Retry failed invocations on the next interval; SKIP LOCKED permits
--     multiple workers, while each order transition remains transactional.
--   * A zero-total online order is payment_status=not_required with a normal
--     reserved inventory deadline. It may enter fulfillment while its
--     reservation is valid, without a provider payment attempt. If it is
--     still pending at expiry, the worker cancels it and releases inventory;
--     it never changes to paid and never creates a provider approval.

-- ---------------------------------------------------------------------------
-- Updated order creation and POS RPCs.
-- ---------------------------------------------------------------------------
create or replace function public.create_online_order(
  p_cart jsonb,p_total integer,p_payment_method text,p_location_id uuid,
  p_customer_id uuid default null,p_order_type text default 'retiro',
  p_order_time text default null,p_promotion_code text default null,
  p_idempotency_key text default null,p_request_fingerprint text default null,
  p_reservation_expires_at timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  q jsonb; idem public.order_idempotency%rowtype; old_o public.orders%rowtype;
  oid uuid; onum bigint; pid text; locked_product_id text; pname text; opt text; qty integer;
  price integer; v_stock integer; v_active boolean; subtotal integer:=0;
  discount integer:=0; total integer:=0; result jsonb;
  promo_id uuid; promo_code text; promo public.promotions%rowtype;
  reservation_expiry timestamptz;
begin
  if p_idempotency_key is null or length(trim(p_idempotency_key))<16
     or length(p_idempotency_key)>200 then raise exception 'Invalid idempotency key'; end if;
  if p_request_fingerprint is null or length(p_request_fingerprint)=0 then raise exception 'Missing request fingerprint'; end if;
  if p_cart is null or jsonb_array_length(p_cart)=0 then raise exception 'El carrito está vacío'; end if;
  if p_payment_method<>'tarjeta' then raise exception 'El checkout online requiere pago con Klap'; end if;
  if p_order_type<>'retiro' then raise exception 'Tipo de pedido no válido'; end if;
  if not exists(select 1 from public.locations where id=p_location_id and active) then raise exception 'El local no existe o está inactivo'; end if;

  insert into public.order_idempotency(idempotency_key,request_fingerprint)
  values(p_idempotency_key,p_request_fingerprint) on conflict do nothing;
  select * into idem from public.order_idempotency where idempotency_key=p_idempotency_key for update;
  if idem.request_fingerprint<>p_request_fingerprint then raise exception 'Idempotency fingerprint conflict'; end if;
  if idem.state='completed' and idem.order_id is not null then
    select * into old_o from public.orders where id=idem.order_id;
    if not found then raise exception 'Idempotency order missing'; end if;
    return jsonb_build_object('success',true,'orderId',old_o.id,'orderNumber',old_o.order_number,
      'subtotal',old_o.subtotal,'discount',old_o.discount_total,'total',old_o.total,'replayed',true);
  end if;
  if idem.state<>'claimed' or idem.order_id is not null then raise exception 'Idempotency claim unavailable'; end if;

  for q in select * from jsonb_array_elements(p_cart) loop
    pid:=q->'product'->>'id'; qty:=(q->>'quantity')::integer;
    if pid is null or qty is null or qty<=0 then raise exception 'Producto o cantidad inválida'; end if;
    select p.name,p.price into pname,price from public.products p where p.id=pid and p.active;
    if not found then raise exception 'Producto no disponible: %',pid; end if;
    subtotal:=subtotal+price*qty;
  end loop;

  result:=public.apply_promotion(nullif(trim(p_promotion_code),''),p_cart,p_customer_id,p_location_id,'online');
  if coalesce((result->>'valid')::boolean,false) then
    promo_id:=(result->'promotion'->>'id')::uuid;
    promo_code:=result->'promotion'->>'code';
    discount:=coalesce((result->>'discount')::integer,0);
  elsif nullif(trim(p_promotion_code),'') is not null then
    raise exception '%',coalesce(result->>'error','La promoción no es válida');
  end if;

  if discount<0 or discount>subtotal then
    raise exception 'Promotion discount is inconsistent with server pricing';
  end if;

  if promo_id is not null then
    select * into promo from public.promotions where id=promo_id for update;
    if not found then raise exception 'Promoción no encontrada'; end if;
    if promo.usage_limit is not null and promo.usage_count>=promo.usage_limit then raise exception 'Promoción agotada'; end if;
    if promo.one_per_customer then
      if p_customer_id is null then raise exception 'Cliente requerido para esta promoción'; end if;
      if exists(select 1 from public.promotion_redemptions where promotion_id=promo.id and customer_id=p_customer_id) then
        raise exception 'Ya utilizaste esta promoción'; end if;
    end if;
  end if;

  total:=greatest(subtotal-discount,0);
  reservation_expiry:=coalesce(p_reservation_expires_at,now()+interval '30 minutes');
  if reservation_expiry<=now() then raise exception 'Invalid reservation expiration'; end if;
  if total=0 and p_reservation_expires_at is not null then
    -- Zero-total orders still reserve inventory, but are immediately payable
    -- without a provider attempt; their reservation still has a deadline.
    null;
  end if;

  insert into public.orders(
    order_type,order_time,payment_method,total,subtotal,discount_total,promotion_id,promotion_code,
    status,location_id,customer_id,order_channel,payment_status,reservation_status,
    reservation_expires_at,online_idempotency_key)
  values(p_order_type,case when nullif(p_order_time,'') is null then null else p_order_time::timestamptz end,
    p_payment_method,total,subtotal,discount,promo_id,promo_code,'pending',p_location_id,p_customer_id,
    'online',case when total=0 then 'not_required' else 'pending' end,'reserved',
    reservation_expiry,p_idempotency_key)
  returning id,order_number into oid,onum;

  -- Lock all inventory rows in deterministic product order before changing any
  -- stock. This prevents reversed-cart deadlocks between concurrent orders.
  for locked_product_id in
    select distinct element->'product'->>'id'
    from jsonb_array_elements(p_cart) as elements(element)
    order by 1
  loop
    perform 1 from public.inventory
    where product_id=locked_product_id and location_id=p_location_id
    for update;
    if not found then raise exception 'Inventory row missing for %',locked_product_id; end if;
  end loop;

  for q in select * from jsonb_array_elements(p_cart) loop
    pid:=q->'product'->>'id'; qty:=(q->>'quantity')::integer; opt:=q->>'option';
    select p.name,p.price into pname,price from public.products p where p.id=pid and p.active;
    select i.stock,i.active into v_stock,v_active from public.inventory i where i.product_id=pid and i.location_id=p_location_id for update;
    if not found or not v_active then raise exception 'Producto no disponible en este local: %',pid; end if;
    if qty>v_stock then raise exception 'No hay suficiente stock de %',pid; end if;
    insert into public.order_items(order_id,product_id,product_name,quantity,unit_price,option) values(oid,pid,pname,qty,price,opt);
    update public.inventory set stock=stock-qty,updated_at=now() where product_id=pid and location_id=p_location_id;
    perform public.record_inventory_movement(pid,p_location_id,-qty,'Pedido online');
  end loop;

  if promo_id is not null and discount>0 then
    insert into public.promotion_redemptions(promotion_id,customer_id,order_id,discount_amount) values(promo_id,p_customer_id,oid,discount);
    update public.promotions set usage_count=usage_count+1 where id=promo_id;
  end if;

  update public.order_idempotency set order_id=oid,state='completed',completed_at=now() where idempotency_key=p_idempotency_key;
  return jsonb_build_object('success',true,'orderId',oid,'orderNumber',onum,'subtotal',subtotal,
    'discount',discount,'total',total,'promotionId',promo_id,'promotionCode',promo_code,'replayed',false);
end
$function$;

-- Recreate both POS overloads without a default on the four-argument function.
-- PostgREST otherwise sees a three-argument request as ambiguous because the
-- four-argument overload can also accept three arguments.
drop function if exists public.create_pos_order(jsonb,text,uuid);
drop function if exists public.create_pos_order(jsonb,text,uuid,uuid);

create or replace function public.create_pos_order(
  p_cart jsonb,p_payment_method text,p_location_id uuid,p_customer_id uuid
)
returns jsonb language plpgsql security definer
set search_path=public,pg_catalog
as $function$
declare
  q jsonb; oid uuid; onum bigint; pid text; locked_product_id text; pname text; opt text; qty integer;
  price integer; v_stock integer; v_active boolean; subtotal integer:=0;
begin
  if p_cart is null or jsonb_array_length(p_cart)=0 then raise exception 'El carrito está vacío'; end if;
  if p_payment_method not in('efectivo','tarjeta','transferencia') then raise exception 'Método de pago no válido'; end if;
  if not exists(select 1 from public.locations where id=p_location_id and active) then raise exception 'El local no existe o está inactivo'; end if;
  if p_customer_id is not null and not exists(select 1 from public.customers where id=p_customer_id) then raise exception 'El cliente no existe'; end if;
  for q in select * from jsonb_array_elements(p_cart) loop
    pid:=q->'product'->>'id'; qty:=(q->>'quantity')::integer;
    if pid is null or qty is null or qty<=0 then raise exception 'Producto o cantidad inválida'; end if;
    select p.name,p.price into pname,price from public.products p where p.id=pid and p.active;
    if not found then raise exception 'Producto no disponible: %',pid; end if;
    subtotal:=subtotal+price*qty;
  end loop;
  insert into public.orders(order_type,payment_method,total,subtotal,discount_total,status,location_id,customer_id,order_channel,payment_status,reservation_status)
  values('presencial',p_payment_method,subtotal,subtotal,0,'completed',p_location_id,p_customer_id,'pos','not_required','not_required')
  returning id,order_number into oid,onum;
  for locked_product_id in
    select distinct element->'product'->>'id'
    from jsonb_array_elements(p_cart) as elements(element)
    order by 1
  loop
    perform 1 from public.inventory
    where product_id=locked_product_id and location_id=p_location_id
    for update;
    if not found then raise exception 'Inventory row missing for %',locked_product_id; end if;
  end loop;
  for q in select * from jsonb_array_elements(p_cart) loop
    pid:=q->'product'->>'id'; qty:=(q->>'quantity')::integer; opt:=q->>'option';
    select p.name,p.price into pname,price from public.products p where p.id=pid and p.active;
    select i.stock,i.active into v_stock,v_active from public.inventory i where i.product_id=pid and i.location_id=p_location_id for update;
    if not found or not v_active then raise exception 'Producto no disponible en este local: %',pid; end if;
    if qty>v_stock then raise exception 'No hay suficiente stock de %',pid; end if;
    insert into public.order_items(order_id,product_id,product_name,quantity,unit_price,option) values(oid,pid,pname,qty,price,opt);
    update public.inventory set stock=stock-qty,updated_at=now() where product_id=pid and location_id=p_location_id;
    perform public.record_inventory_movement(pid,p_location_id,-qty,'Venta presencial');
  end loop;
  return jsonb_build_object('success',true,'orderId',oid,'orderNumber',onum,'subtotal',subtotal,'discount',0,'total',subtotal);
end
$function$;

create or replace function public.create_pos_order(p_cart jsonb,p_payment_method text,p_location_id uuid)
returns jsonb language sql security definer set search_path=public,pg_catalog
as $function$ select public.create_pos_order($1,$2,$3,null::uuid); $function$;

-- POS and online cancellation both lock the order first. Paid/fulfilled online
-- reservations use the explicit compensation path and are not silently released.
create or replace function public.cancel_order(p_order_id uuid)
returns jsonb language plpgsql security definer
set search_path=public,pg_catalog
as $function$
declare o public.orders%rowtype; i record; redemption_count integer;
begin
  select * into o from public.orders where id=p_order_id for update;
  if not found then raise exception 'Pedido no encontrado'; end if;
  if o.status='cancelled' then raise exception 'El pedido ya está cancelado'; end if;
  if o.status not in('pending','preparing','ready','completed') then raise exception 'El pedido no puede ser cancelado desde su estado actual'; end if;

  if o.order_channel='online' then
    update public.payments set status='cancelled',cancelled_at=now()
      where order_id=p_order_id and status='pending';
    if o.payment_status in ('approved','late_approved')
       or o.reservation_status='committed'
       or o.status in ('preparing','ready','completed') then
      -- Paid cancellation is separate from refunds and inventory
      -- compensation. Keep the consumed stock committed; a separately
      -- authorized compensation workflow may restore it later.
      if o.reservation_status='reserved' then
        perform public.commit_order_reservation(p_order_id);
      end if;
    else
      update public.orders set payment_status=case when payment_status in('pending','rejected') then 'cancelled' else payment_status end where id=p_order_id;
      perform public.release_order_reservations(p_order_id,'order_cancelled');
    end if;
  else
    if o.status in ('preparing','ready','completed') then
      -- Prepared/completed food is not returned to sellable inventory.
      null;
    else
      -- Promotion is locked before inventory to preserve lock ordering.
      if o.promotion_id is not null then perform 1 from public.promotions where id=o.promotion_id for update; end if;
      for i in select product_id,quantity from public.order_items
        where order_id=p_order_id order by product_id loop
        perform 1 from public.inventory where product_id=i.product_id and location_id=o.location_id for update;
        if not found then raise exception 'No existe inventario para %',i.product_id; end if;
        update public.inventory set stock=stock+i.quantity,updated_at=now() where product_id=i.product_id and location_id=o.location_id;
        insert into public.inventory_movements(product_id,location_id,quantity_change,reason) values(i.product_id,o.location_id,i.quantity,'Pedido cancelado');
      end loop;
      if o.promotion_id is not null then
        delete from public.promotion_redemptions where order_id=p_order_id and promotion_id=o.promotion_id;
        get diagnostics redemption_count=row_count;
        if redemption_count>0 then update public.promotions set usage_count=greatest(usage_count-1,0) where id=o.promotion_id; end if;
      end if;
    end if;
  end if;

  update public.orders set status='cancelled' where id=p_order_id;
  return jsonb_build_object('success',true,'status','cancelled');
end
$function$;

-- ---------------------------------------------------------------------------
-- Permissions. New tables have no direct mutation grant, even to service_role.
-- Server routes call only SECURITY DEFINER RPCs with a trusted search_path.
-- ---------------------------------------------------------------------------
revoke all on function public.claim_online_order_idempotency(text,text) from public,anon,authenticated;
grant execute on function public.claim_online_order_idempotency(text,text) to service_role;
revoke all on function public._release_order_reservation(uuid,text,boolean)
  from public,anon,authenticated,service_role;
revoke all on function public.create_payment_attempt(uuid,text,timestamptz) from public,anon,authenticated;
grant execute on function public.create_payment_attempt(uuid,text,timestamptz) to service_role;
revoke all on function public.set_payment_provider_reference(uuid,text) from public,anon,authenticated;
grant execute on function public.set_payment_provider_reference(uuid,text) to service_role;
revoke all on function public.get_payment_for_provider_reference(uuid,text) from public,anon,authenticated;
grant execute on function public.get_payment_for_provider_reference(uuid,text) to service_role;
revoke all on function public.mark_payment_unknown(uuid,text) from public,anon,authenticated;
grant execute on function public.mark_payment_unknown(uuid,text) to service_role;
revoke all on function public.record_payment_event(text,text,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.record_payment_event(text,text,text,uuid,jsonb) to service_role;
revoke all on function public.transition_payment_event(text,text,text) from public,anon,authenticated;
grant execute on function public.transition_payment_event(text,text,text) to service_role;
revoke all on function public.approve_payment(uuid,text,integer,timestamptz) from public,anon,authenticated;
grant execute on function public.approve_payment(uuid,text,integer,timestamptz) to service_role;
revoke all on function public.record_payment_refund(uuid,text) from public,anon,authenticated;
grant execute on function public.record_payment_refund(uuid,text) to service_role;
revoke all on function public.reject_payment(uuid,text) from public,anon,authenticated;
grant execute on function public.reject_payment(uuid,text) to service_role;
revoke all on function public.expire_payment(uuid) from public,anon,authenticated;
grant execute on function public.expire_payment(uuid) to service_role;
revoke all on function public.expire_order_reservations() from public,anon,authenticated;
grant execute on function public.expire_order_reservations() to service_role;
revoke all on function public.release_order_reservations(uuid,text) from public,anon,authenticated;
grant execute on function public.release_order_reservations(uuid,text) to service_role;
revoke all on function public.compensate_committed_reservation(uuid,text) from public,anon,authenticated;
grant execute on function public.compensate_committed_reservation(uuid,text) to service_role;
revoke all on function public.commit_order_reservation(uuid) from public,anon,authenticated;
grant execute on function public.commit_order_reservation(uuid) to service_role;

-- Revoke obsolete online execution. The old function definition remains only
-- for guarded rollback and cannot bypass idempotency.
revoke all on function public.create_online_order(
  jsonb,integer,text,uuid,uuid,text,text,text
) from public,anon,authenticated,service_role;

revoke all on function public.create_online_order(
  jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz
) from public,anon,authenticated;
grant execute on function public.create_online_order(
  jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz
) to service_role;

revoke all on function public.create_pos_order(jsonb,text,uuid,uuid)
  from public,anon,authenticated;
revoke all on function public.create_pos_order(jsonb,text,uuid)
  from public,anon,authenticated;
grant execute on function public.create_pos_order(jsonb,text,uuid,uuid) to service_role;
grant execute on function public.create_pos_order(jsonb,text,uuid) to service_role;

-- Product creation is server-admin functionality. Neither the obsolete
-- text/category overload nor the UUID/category-id overload is callable by
-- browser roles; the application route uses the server-side client.
revoke all on function public.create_product_with_inventory(
  text,text,text,integer,text,boolean
) from public,anon,authenticated;
revoke all on function public.create_product_with_inventory(
  text,text,uuid,integer,text,boolean
) from public,anon,authenticated;
grant execute on function public.create_product_with_inventory(
  text,text,text,integer,text,boolean
) to service_role;
grant execute on function public.create_product_with_inventory(
  text,text,uuid,integer,text,boolean
) to service_role;
revoke all on function public.cancel_order(uuid) from public,anon,authenticated;
grant execute on function public.cancel_order(uuid) to service_role;

commit;

-- ===========================================================================
-- Guarded rollback. Run manually only after stopping application traffic.
-- It restores the captured definitions and ACLs, then removes Phase 1 objects.
-- ===========================================================================
-- begin;
-- do $rollback$
-- declare r record; g record; grantee text;
-- begin
--   drop function if exists public.create_online_order(
--     jsonb,integer,text,uuid,uuid,text,text,text,text,text,timestamptz);
--   for r in select * from public.hanami_phase1_rpc_backup loop
--     execute r.definition;
--     execute format('revoke all on function %s from public,anon,authenticated,service_role',r.signature);
--     if r.acl is not null then
--       for g in select * from aclexplode(r.acl) loop
--         if g.grantee=0 then grantee='public';
--         else select rolname into grantee from pg_roles where oid=g.grantee;
--         end if;
--         execute format('grant %s on function %s to %s',
--           g.privilege_type,r.signature,quote_ident(grantee));
--       end loop;
--     end if;
--   end loop;
-- end
-- $rollback$;
-- do $rollback_guard$
-- begin
--   if exists(select 1 from public.payments)
--      or exists(select 1 from public.payment_events)
--      or exists(select 1 from public.order_idempotency) then
--     raise exception 'Rollback refused: transactional payment infrastructure records exist';
--   end if;
-- end
-- $rollback_guard$;
-- drop trigger if exists orders_prevent_unpaid_fulfillment on public.orders;
-- drop trigger if exists payments_touch_updated_at on public.payments;
-- drop function if exists public.prevent_unpaid_online_fulfillment();
-- drop function if exists public._release_order_reservation(uuid,text,boolean);
-- drop function if exists public.release_order_reservations(uuid,text);
-- drop function if exists public.compensate_committed_reservation(uuid,text);
-- drop function if exists public.commit_order_reservation(uuid);
-- drop function if exists public.claim_online_order_idempotency(text,text);
-- drop function if exists public.create_payment_attempt(uuid,text,timestamptz);
-- drop function if exists public.set_payment_provider_reference(uuid,text);
-- drop function if exists public.get_payment_for_provider_reference(uuid,text);
-- drop function if exists public.mark_payment_unknown(uuid,text);
-- drop function if exists public.record_payment_event(text,text,text,uuid,jsonb);
-- drop function if exists public.transition_payment_event(text,text,text);
-- drop function if exists public.approve_payment(uuid,text,integer,timestamptz);
-- drop function if exists public.record_payment_refund(uuid,text);
-- drop function if exists public.reject_payment(uuid,text);
-- drop function if exists public.expire_payment(uuid);
-- drop function if exists public.expire_order_reservations();
-- drop function if exists public.touch_payment_updated_at();
-- drop table if exists public.payment_events;
-- drop table if exists public.payments;
-- drop table if exists public.order_idempotency;
-- drop table if exists public.hanami_phase1_rpc_backup;
-- alter table public.orders drop constraint if exists orders_order_channel_check;
-- alter table public.orders drop constraint if exists orders_payment_status_check;
-- alter table public.orders drop constraint if exists orders_reservation_status_check;
-- alter table public.orders drop constraint if exists orders_approved_timestamp_check;
-- alter table public.orders drop constraint if exists orders_zero_total_payment_check;
-- alter table public.orders drop constraint if exists orders_online_payment_required_check;
-- alter table public.orders drop column if exists online_idempotency_key;
-- alter table public.orders drop column if exists reservation_released_at;
-- alter table public.orders drop column if exists reservation_committed_at;
-- alter table public.orders drop column if exists reservation_expires_at;
-- alter table public.orders drop column if exists payment_expires_at;
-- alter table public.orders drop column if exists payment_approved_at;
-- alter table public.orders drop column if exists payment_status;
-- alter table public.orders drop column if exists order_channel;
-- alter table public.orders drop column if exists reservation_status;
-- alter table public.payments drop column if exists unknown_reason;
-- alter table public.payments drop column if exists unknown_at;
-- commit;

-- See KLAP_PHASE1_STAGING_TESTS.sql for executable staging tests.
