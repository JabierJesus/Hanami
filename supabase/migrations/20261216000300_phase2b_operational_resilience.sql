-- Phase 2B: durable rate limiting and payment reconciliation.
-- This migration is intentionally not applied to the existing local database
-- in this phase. Apply only to a disposable/hosted staging project after review.

-- Harden inherited SECURITY DEFINER overloads from the public baseline. The
-- explicit allow-list is not needed: every public SECURITY DEFINER function
-- must resolve only trusted application objects and pg_catalog.
do $harden_definers$
declare f record;
begin
  for f in
    select p.oid::regprocedure as signature
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.prosecdef
  loop
    execute format('alter function %s set search_path=public,pg_catalog',f.signature);
  end loop;
end
$harden_definers$;

create table if not exists public.rate_limit_buckets (
  scope text not null,
  subject_hash text not null,
  window_started_at timestamptz not null,
  window_seconds integer not null check (window_seconds between 1 and 86400),
  hits integer not null default 0 check (hits >= 0),
  expires_at timestamptz not null,
  primary key (scope, subject_hash, window_started_at)
);

revoke all on public.rate_limit_buckets from public, anon, authenticated, service_role;
alter table public.rate_limit_buckets enable row level security;

create or replace function public.consume_rate_limit(
  p_scope text,
  p_subject_hash text,
  p_limit integer,
  p_window_seconds integer
)
returns table(allowed boolean, current_hits integer, retry_after_seconds integer)
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  v_started timestamptz;
  v_expires timestamptz;
  v_hits integer;
begin
  if nullif(trim(p_scope),'') is null or nullif(trim(p_subject_hash),'') is null
     or p_limit<1 or p_window_seconds<1 or p_window_seconds>86400 then
    raise exception 'invalid rate limit arguments';
  end if;
  v_started:=to_timestamp(floor(extract(epoch from clock_timestamp())/p_window_seconds)*p_window_seconds);
  v_expires:=v_started+(p_window_seconds||' seconds')::interval;
  insert into public.rate_limit_buckets(scope,subject_hash,window_started_at,
    window_seconds,hits,expires_at)
  values(trim(p_scope),trim(p_subject_hash),v_started,p_window_seconds,1,v_expires)
  on conflict(scope,subject_hash,window_started_at) do update
    set hits=public.rate_limit_buckets.hits+1,
        expires_at=excluded.expires_at,
        window_seconds=excluded.window_seconds
  returning hits into v_hits;
  return query select v_hits<=p_limit,v_hits,
    greatest(1,ceil(extract(epoch from (v_expires-clock_timestamp())))::integer);
end
$function$;

create or replace function public.cleanup_rate_limit_buckets(p_before timestamptz default now())
returns integer
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare deleted_count integer;
begin
  delete from public.rate_limit_buckets where expires_at<p_before;
  get diagnostics deleted_count=row_count;
  return deleted_count;
end
$function$;

revoke all on function public.consume_rate_limit(text,text,integer,integer) from public,anon,authenticated;
grant execute on function public.consume_rate_limit(text,text,integer,integer) to service_role;
revoke all on function public.cleanup_rate_limit_buckets(timestamptz) from public,anon,authenticated;
grant execute on function public.cleanup_rate_limit_buckets(timestamptz) to service_role;

create table if not exists public.payment_reconciliation_cases (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references public.payments(id) on delete restrict,
  order_id uuid not null references public.orders(id) on delete restrict,
  case_type text not null check (case_type in
    ('unknown_payment','late_approval','duplicate_charge','event_conflict','order_payment_mismatch')),
  status text not null default 'open' check (status in
    ('open','claimed','resolved','escalated')),
  priority text not null default 'normal' check (priority in ('normal','high','critical')),
  reason text not null,
  attempt_count integer not null default 0 check (attempt_count>=0),
  max_attempts integer not null default 5 check (max_attempts between 1 and 20),
  next_attempt_at timestamptz not null default now(),
  last_attempt_at timestamptz,
  claimed_at timestamptz,
  claimed_by text,
  evidence jsonb not null default '{}'::jsonb,
  resolution_code text,
  resolution_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  resolved_at timestamptz
);

alter table public.payment_reconciliation_cases
  add column if not exists max_attempts integer not null default 5;
alter table public.payment_reconciliation_cases
  drop constraint if exists payment_reconciliation_cases_max_attempts_check;
alter table public.payment_reconciliation_cases
  add constraint payment_reconciliation_cases_max_attempts_check
  check (max_attempts between 1 and 20);

create unique index if not exists payment_reconciliation_open_uq
  on public.payment_reconciliation_cases(payment_id,case_type)
  where status in ('open','claimed');
create index if not exists payment_reconciliation_queue_idx
  on public.payment_reconciliation_cases(status,next_attempt_at,priority,created_at);
create index if not exists payment_reconciliation_order_idx
  on public.payment_reconciliation_cases(order_id,created_at);

alter table public.payment_reconciliation_cases enable row level security;
revoke all on public.payment_reconciliation_cases from public,anon,authenticated,service_role;
grant select on public.payment_reconciliation_cases to service_role;

create table if not exists public.payment_reconciliation_audit (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.payment_reconciliation_cases(id) on delete cascade,
  action text not null check (action in ('created','claimed','retry_scheduled','resolved','escalated')),
  actor text not null,
  note text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.payment_reconciliation_audit enable row level security;
revoke all on public.payment_reconciliation_audit from public,anon,authenticated,service_role;
grant select on public.payment_reconciliation_audit to service_role;

create table if not exists public.payment_reconciliation_runs (
  id uuid primary key default gen_random_uuid(),
  trigger_name text not null,
  status text not null check (status in ('running','completed','skipped','failed')),
  recovered_count integer not null default 0 check (recovered_count >= 0),
  escalated_count integer not null default 0 check (escalated_count >= 0),
  error_message text,
  started_at timestamptz not null default now(),
  completed_at timestamptz
);

alter table public.payment_reconciliation_runs enable row level security;
revoke all on public.payment_reconciliation_runs from public,anon,authenticated,service_role;
grant select on public.payment_reconciliation_runs to service_role;

create or replace function public.maintain_payment_reconciliation_queue(
  p_trigger_name text default 'pg_cron'
)
returns jsonb
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  v_run_id uuid;
  v_started timestamptz := clock_timestamp();
  v_recovered integer := 0;
  v_escalated integer := 0;
  v_error text;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('hanami.payment_reconciliation_maintenance', 0)) then
    insert into public.payment_reconciliation_runs(trigger_name,status,started_at,completed_at)
    values(left(coalesce(nullif(trim(p_trigger_name),''),'pg_cron'),100),'skipped',v_started,clock_timestamp());
    return jsonb_build_object('status','skipped','reason','already_running');
  end if;

  insert into public.payment_reconciliation_runs(trigger_name,status,started_at)
  values(left(coalesce(nullif(trim(p_trigger_name),''),'pg_cron'),100),'running',v_started)
  returning id into v_run_id;

  begin
    -- Recovery is internal bookkeeping only. It deliberately does not change
    -- attempt_count because no provider operation was performed.
    update public.payment_reconciliation_cases
    set status='open',claimed_at=null,claimed_by=null,
        next_attempt_at=least(next_attempt_at,now()),updated_at=now()
    where status='claimed' and claimed_at < now()-interval '10 minutes';
    get diagnostics v_recovered = row_count;

    insert into public.payment_reconciliation_audit(case_id,action,actor,note,metadata)
    select id,'retry_scheduled','scheduler',
      'Recovered abandoned reconciliation claim without incrementing attempts',
      jsonb_build_object('recovered_at',now())
    from public.payment_reconciliation_cases
    where status='open' and updated_at >= v_started;

    update public.payment_reconciliation_cases
    set status='escalated',resolution_code='scheduler_stale_case',
        resolution_note='Case exceeded the internal reconciliation age limit',
        claimed_at=null,claimed_by=null,updated_at=now()
    where status='open'
      and (created_at < now()-interval '24 hours' or attempt_count >= max_attempts);
    get diagnostics v_escalated = row_count;

    insert into public.payment_reconciliation_audit(case_id,action,actor,note,metadata)
    select id,'escalated','scheduler',resolution_note,
      jsonb_build_object('escalated_at',now())
    from public.payment_reconciliation_cases
    where status='escalated' and updated_at >= v_started
      and resolution_code='scheduler_stale_case';

    update public.payment_reconciliation_runs
    set status='completed',recovered_count=v_recovered,
        escalated_count=v_escalated,completed_at=clock_timestamp()
    where id=v_run_id;
    return jsonb_build_object('status','completed','recovered_count',v_recovered,
      'escalated_count',v_escalated,'run_id',v_run_id);
  exception when others then
    v_error:=left(sqlerrm,500);
    update public.payment_reconciliation_runs
    set status='failed',error_message=v_error,completed_at=clock_timestamp()
    where id=v_run_id;
    return jsonb_build_object('status','failed','run_id',v_run_id,'error',v_error);
  end;
end
$function$;

create or replace function public.enqueue_payment_reconciliation(
  p_payment_id uuid,
  p_case_type text,
  p_reason text,
  p_priority text default 'normal',
  p_evidence jsonb default '{}'::jsonb
)
returns public.payment_reconciliation_cases
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  p public.payments%rowtype;
  c public.payment_reconciliation_cases%rowtype;
begin
  if p_reason is null or length(trim(p_reason))=0 then raise exception 'reconciliation reason is required'; end if;
  select * into p from public.payments where id=p_payment_id;
  if not found then raise exception 'payment not found'; end if;
  insert into public.payment_reconciliation_cases(payment_id,order_id,case_type,priority,reason,evidence)
  values(p.id,p.order_id,p_case_type,p_priority,trim(p_reason),coalesce(p_evidence,'{}'::jsonb))
  on conflict(payment_id,case_type) where status in ('open','claimed') do update
    set reason=excluded.reason,evidence=excluded.evidence,priority=excluded.priority,updated_at=now()
  returning * into c;
  insert into public.payment_reconciliation_audit(case_id,action,actor,note,metadata)
  values(c.id,'created','system',c.reason,jsonb_build_object('payment_id',c.payment_id))
  on conflict do nothing;
  return c;
end
$function$;

create or replace function public.claim_payment_reconciliation(
  p_worker_id text,p_limit integer default 20
)
returns setof public.payment_reconciliation_cases
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare c public.payment_reconciliation_cases%rowtype;
begin
  if nullif(trim(p_worker_id),'') is null or p_limit<1 or p_limit>100 then
    raise exception 'invalid reconciliation worker arguments';
  end if;
  update public.payment_reconciliation_cases
  set status='escalated',resolution_code='automatic_retry_exhausted',
      resolution_note='Automatic reconciliation retry limit reached',
      resolved_at=null,updated_at=now()
  where status in ('open','claimed') and attempt_count>=max_attempts
    and next_attempt_at<=now();
  insert into public.payment_reconciliation_audit(case_id,action,actor,note,metadata)
  select id,'escalated','system','Automatic retry limit reached',
         jsonb_build_object('attempt_count',attempt_count,'max_attempts',max_attempts)
  from public.payment_reconciliation_cases
  where status='escalated' and resolution_code='automatic_retry_exhausted'
    and updated_at>=now()-interval '1 second';
  for c in
    select * from public.payment_reconciliation_cases
    where status in ('open','claimed') and next_attempt_at<=now()
      and (status='open' or claimed_at<now()-interval '10 minutes')
    order by case priority when 'critical' then 1 when 'high' then 2 else 3 end,created_at
    for update skip locked limit p_limit
  loop
    update public.payment_reconciliation_cases
    set status='claimed',claimed_at=now(),claimed_by=left(trim(p_worker_id),100),
        attempt_count=attempt_count+1,last_attempt_at=now(),updated_at=now()
    where id=c.id returning * into c;
    insert into public.payment_reconciliation_audit(case_id,action,actor,metadata)
    values(c.id,'claimed',left(trim(p_worker_id),100),jsonb_build_object('attempt',c.attempt_count));
    return next c;
  end loop;
end
$function$;

create or replace function public.schedule_payment_reconciliation_retry(
  p_case_id uuid,p_worker_id text,p_delay_seconds integer,p_note text default null
)
returns public.payment_reconciliation_cases
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare c public.payment_reconciliation_cases%rowtype;
  v_delay integer;
begin
  if p_delay_seconds<1 or p_delay_seconds>86400 then raise exception 'invalid retry delay'; end if;
  select * into c from public.payment_reconciliation_cases
  where id=p_case_id and status='claimed' and claimed_by=left(trim(p_worker_id),100)
  for update;
  if not found then raise exception 'reconciliation claim is not owned by worker'; end if;
  v_delay:=greatest(p_delay_seconds,
    least(86400, (30 * power(2, greatest(c.attempt_count-1,0)))::integer));
  update public.payment_reconciliation_cases
  set status='open',next_attempt_at=now()+make_interval(secs=>v_delay),
      claimed_at=null,claimed_by=null,updated_at=now()
  where id=p_case_id and status='claimed' and claimed_by=left(trim(p_worker_id),100)
  returning * into c;
  if not found then raise exception 'reconciliation claim is not owned by worker'; end if;
  insert into public.payment_reconciliation_audit(case_id,action,actor,note,metadata)
  values(c.id,'retry_scheduled',left(trim(p_worker_id),100),p_note,jsonb_build_object('delay_seconds',v_delay));
  return c;
end
$function$;

create or replace function public.resolve_payment_reconciliation(
  p_case_id uuid,p_status text,p_resolution_code text,p_note text,p_actor text
)
returns public.payment_reconciliation_cases
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare c public.payment_reconciliation_cases%rowtype;
begin
  if p_status not in ('resolved','escalated') or nullif(trim(p_resolution_code),'') is null
     or nullif(trim(p_note),'') is null or nullif(trim(p_actor),'') is null then
    raise exception 'resolution requires status, code, note and actor';
  end if;
  update public.payment_reconciliation_cases
  set status=p_status,resolution_code=left(trim(p_resolution_code),100),
      resolution_note=left(trim(p_note),2000),resolved_at=case when p_status='resolved' then now() else null end,
      claimed_at=null,claimed_by=null,updated_at=now()
  where id=p_case_id and status in ('open','claimed')
  returning * into c;
  if not found then raise exception 'reconciliation case is already closed or missing'; end if;
  insert into public.payment_reconciliation_audit(case_id,action,actor,note,metadata)
  values(c.id,p_status,left(trim(p_actor),100),c.resolution_note,jsonb_build_object('resolution_code',c.resolution_code));
  return c;
end
$function$;

create or replace function public.enqueue_reconciliation_from_payment()
returns trigger
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
begin
  if new.requires_reconciliation then
    perform public.enqueue_payment_reconciliation(
      new.id,
      case
        when new.status='late_approved' then 'late_approval'
        when new.status='unknown' then 'unknown_payment'
        else 'order_payment_mismatch'
      end,
      coalesce(new.reconciliation_reason,'payment requires reconciliation'),
      case when new.status='late_approved' then 'high' else 'normal' end);
  end if;
  return new;
end
$function$;

drop trigger if exists payments_enqueue_reconciliation on public.payments;
create trigger payments_enqueue_reconciliation
after insert or update of status,requires_reconciliation,reconciliation_reason on public.payments
for each row execute function public.enqueue_reconciliation_from_payment();

create or replace function public.enqueue_reconciliation_from_event()
returns trigger
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
begin
  if new.processing_status='needs_reconciliation' and new.payment_id is not null then
    perform public.enqueue_payment_reconciliation(new.payment_id,'event_conflict',
      coalesce(new.reconciliation_reason,'payment event needs reconciliation'),'high',
      jsonb_build_object('event_id',new.id,'event_key',new.event_key));
  end if;
  return new;
end
$function$;

drop trigger if exists payment_events_enqueue_reconciliation on public.payment_events;
create trigger payment_events_enqueue_reconciliation
after insert or update of processing_status,reconciliation_reason on public.payment_events
for each row execute function public.enqueue_reconciliation_from_event();

-- Backfill only already-flagged cases when this migration is applied to a
-- hosted staging project with existing Phase 1 payment records.
do $backfill_reconciliation$
declare p record; e record;
begin
  for p in select id,status,reconciliation_reason from public.payments
    where requires_reconciliation loop
    perform public.enqueue_payment_reconciliation(
      p.id,
      case when p.status='late_approved' then 'late_approval'
           when p.status='unknown' then 'unknown_payment'
           else 'order_payment_mismatch' end,
      coalesce(p.reconciliation_reason,'payment requires reconciliation'),
      case when p.status='late_approved' then 'high' else 'normal' end);
  end loop;
  for e in select payment_id,reconciliation_reason from public.payment_events
    where processing_status='needs_reconciliation' and payment_id is not null loop
    perform public.enqueue_payment_reconciliation(e.payment_id,'event_conflict',
      coalesce(e.reconciliation_reason,'payment event needs reconciliation'),'high');
  end loop;
end
$backfill_reconciliation$;

revoke all on function public.enqueue_payment_reconciliation(uuid,text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.enqueue_payment_reconciliation(uuid,text,text,text,jsonb) to service_role;
revoke all on function public.claim_payment_reconciliation(text,integer) from public,anon,authenticated;
grant execute on function public.claim_payment_reconciliation(text,integer) to service_role;
revoke all on function public.schedule_payment_reconciliation_retry(uuid,text,integer,text) from public,anon,authenticated;
grant execute on function public.schedule_payment_reconciliation_retry(uuid,text,integer,text) to service_role;
revoke all on function public.resolve_payment_reconciliation(uuid,text,text,text,text) from public,anon,authenticated;
grant execute on function public.resolve_payment_reconciliation(uuid,text,text,text,text) to service_role;
revoke all on function public.maintain_payment_reconciliation_queue(text) from public,anon,authenticated;
grant execute on function public.maintain_payment_reconciliation_queue(text) to service_role;
revoke all on function public.enqueue_reconciliation_from_payment() from public,anon,authenticated;
revoke all on function public.enqueue_reconciliation_from_event() from public,anon,authenticated;
