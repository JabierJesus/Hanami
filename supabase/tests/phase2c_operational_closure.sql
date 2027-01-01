-- Execute only against a disposable database loaded with the full migration chain.
begin;

do $tests$
declare
  v_order_id uuid;
  v_payment_id uuid;
  v_case_id uuid;
  v_attempts integer;
  v_case_status text;
  v_before_status text;
  v_before_payment_status text;
  v_result jsonb;
  v_next_attempt timestamptz;
  v_cleanup integer;
  v_open_cases integer;
begin
  insert into public.orders(order_type,payment_method,total,status,location_id,order_channel,
    payment_status,reservation_status,reservation_expires_at)
  values('retiro','tarjeta',1800,'pending',null,'online','unknown','reserved',now()+interval '30 minutes')
  returning id into v_order_id;

  insert into public.payments(order_id,attempt_number,idempotency_key,amount,status,
    unknown_at,unknown_reason,requires_reconciliation,reconciliation_reason)
  values(v_order_id,1,'phase2c-synthetic-idempotency',1800,'unknown',now(),
    'phase2c synthetic unknown',true,'provider_outcome_unknown')
  returning id into v_payment_id;

  select id into v_case_id from public.payment_reconciliation_cases
  where payment_id=v_payment_id and status in ('open','claimed');
  if v_case_id is null then raise exception 'reconciliation case was not created'; end if;

  -- Re-enqueueing the same payment/type is idempotent.
  perform public.enqueue_payment_reconciliation(v_payment_id,'unknown_payment','same case');
  select count(*) into v_open_cases from public.payment_reconciliation_cases
  where payment_id=v_payment_id and case_type='unknown_payment' and status in ('open','claimed');
  if v_open_cases<>1 then raise exception 'reconciliation enqueue is not idempotent'; end if;

  select status,payment_status into v_before_status,v_before_payment_status
  from public.orders where id=v_order_id;

  select attempt_count into v_attempts from public.claim_payment_reconciliation('phase2c-worker',10)
  where id=v_case_id;
  if v_attempts<>1 then raise exception 'initial claim did not increment exactly once'; end if;

  -- Simulate an interrupted worker without changing financial state.
  update public.payment_reconciliation_cases
  set claimed_at=now()-interval '20 minutes'
  where id=v_case_id;
  v_result:=public.maintain_payment_reconciliation_queue('phase2c-test');
  if v_result->>'status'<>'completed' then raise exception 'maintenance did not complete: %',v_result; end if;
  select attempt_count,status into v_attempts,v_case_status
  from public.payment_reconciliation_cases where id=v_case_id;
  if v_attempts<>1 or v_case_status<>'open' then
    raise exception 'abandoned worker recovery changed attempts or status';
  end if;

  select attempt_count into v_attempts from public.claim_payment_reconciliation('phase2c-worker-2',10)
  where id=v_case_id;
  select next_attempt_at into v_next_attempt
  from public.schedule_payment_reconciliation_retry(v_case_id,'phase2c-worker-2',1,'backoff test');
  if v_next_attempt < now()+interval '20 seconds' then raise exception 'minimum backoff was not applied'; end if;

  -- Exhaustion escalates without changing the order/payment ledger.
  update public.payment_reconciliation_cases
  set status='open',attempt_count=max_attempts,next_attempt_at=now()
  where id=v_case_id;
  v_result:=public.maintain_payment_reconciliation_queue('phase2c-test');
  select status into v_case_status from public.payment_reconciliation_cases where id=v_case_id;
  if v_case_status<>'escalated' then raise exception 'exhausted case was not escalated'; end if;

  select count(*) into v_cleanup
  from public.rate_limit_buckets;
  perform public.consume_rate_limit('phase2c-cleanup','synthetic-cleanup',1,60);
  if public.cleanup_rate_limit_buckets(now()+interval '1 day')<1 then
    raise exception 'expired rate-limit bucket was not cleaned';
  end if;

  if (select status from public.orders where id=v_order_id)<>v_before_status
     or (select payment_status from public.orders where id=v_order_id)<>v_before_payment_status
     or (select status from public.payments where id=v_payment_id)<>'unknown' then
    raise exception 'maintenance altered financial state';
  end if;

end
$tests$;

rollback;
