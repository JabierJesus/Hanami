-- Execute only against a disposable database loaded with the full migration chain.
begin;

do $tests$
declare
  first_limit record;
  second_limit record;
  order_id uuid;
  v_payment_id uuid;
  case_id uuid;
  claimed_count integer;
  resolved_status text;
begin
  select * into first_limit from public.consume_rate_limit('test','synthetic-subject',1,60);
  if not first_limit.allowed then raise exception 'first rate-limit request was blocked'; end if;
  select * into second_limit from public.consume_rate_limit('test','synthetic-subject',1,60);
  if second_limit.allowed or second_limit.retry_after_seconds<1 then
    raise exception 'atomic rate limit window failed';
  end if;

  insert into public.orders(order_type,payment_method,total,status,location_id,order_channel,
    payment_status,reservation_status,reservation_expires_at)
  values('retiro','tarjeta',1000,'pending',null,'online','unknown','reserved',now()+interval '30 minutes')
  returning id into order_id;
  insert into public.payments(order_id,attempt_number,idempotency_key,amount,status,
    unknown_at,unknown_reason,requires_reconciliation,reconciliation_reason)
  values(order_id,1,'phase2b-synthetic-idempotency',1000,'unknown',now(),
    'synthetic unknown',true,'provider_outcome_unknown')
  returning id into v_payment_id;

  select id into case_id from public.payment_reconciliation_cases
  where payment_reconciliation_cases.payment_id=v_payment_id
    and status in ('open','claimed') limit 1;
  if case_id is null then raise exception 'unknown payment was not queued'; end if;

  select count(*) into claimed_count
  from public.claim_payment_reconciliation('synthetic-worker',10)
  where id=case_id;
  if claimed_count<>1 then raise exception 'reconciliation claim failed'; end if;

  select status into resolved_status from public.resolve_payment_reconciliation(
    case_id,'escalated','synthetic_review','Synthetic escalation for regression','synthetic-worker');
  if resolved_status<>'escalated' then raise exception 'reconciliation resolution failed'; end if;
end
$tests$;

rollback;
