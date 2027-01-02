-- Focused CRM/marketing security regression. Runs only in a disposable database.
set local role service_role;

do $test$
declare
  v_customer uuid := '99999999-9999-4999-8999-999999999991';
  v_suppressed uuid := '99999999-9999-4999-8999-999999999992';
  v_campaign uuid;
  v_code text;
  v_result jsonb;
  v_count integer;
  v_promotion_id uuid;
  v_order_id uuid;
  v_loyalty_program uuid := '99999999-9999-4999-8999-999999999993';
  v_loyalty_order uuid;
  v_loyalty_result jsonb;
begin
  insert into public.customers(id,name,phone,email,marketing_consent)
  values(v_customer,'CRM Consent Customer','+56999999991','crm-consent@example.invalid',false),
        (v_suppressed,'CRM Suppressed Customer','+56999999992','crm-suppressed@example.invalid',false)
  on conflict (id) do nothing;
  perform public.record_customer_marketing_consent(v_customer,'hanami',true,'regression');

  insert into public.marketing_campaigns(brand_id,name,subject,template_key,template_html,template_text,segment,coupon_config,status)
  values('hanami','CRM regression campaign','Hola {{customerName}}','promotional_newsletter',
    '<p>{{customerName}}</p><a href="{{unsubscribeUrl}}">Baja</a>',
    'Hola {{customerName}} {{unsubscribeUrl}}','{}'::jsonb,
    jsonb_build_object('type','fixed','discountValue',500), 'draft')
  returning id into v_campaign;

  select public.preview_marketing_campaign(v_campaign)->>'recipientCount' into v_count;
  if v_count <> 1 then raise exception 'Expected one consented recipient, got %', v_count; end if;

  select public.enqueue_marketing_campaign(v_campaign,'http://localhost:3000') into v_result;
  if coalesce((v_result->>'queued')::integer,0) <> 1 then raise exception 'Expected one queued CRM recipient: %', v_result; end if;
  if (select count(*) from public.email_outbox where campaign_id = v_campaign) <> 1 then raise exception 'CRM outbox duplicate or missing'; end if;
  if (select count(*) from public.campaign_coupon_issuances where campaign_id = v_campaign) <> 1 then raise exception 'CRM coupon missing'; end if;

  select public.enqueue_marketing_campaign(v_campaign,'http://localhost:3000') into v_result;
  if coalesce((v_result->>'queued')::integer,0) <> 0 then raise exception 'CRM campaign enqueue was not idempotent: %', v_result; end if;

  select coupon_code into v_code from public.campaign_coupon_issuances where campaign_id = v_campaign limit 1;
  if coalesce((public.validate_promotion(v_code,v_suppressed,null,'online')->>'valid')::boolean,true) then raise exception 'Customer-specific coupon accepted for another customer'; end if;

  select promotion_id into v_promotion_id from public.campaign_coupon_issuances where campaign_id = v_campaign and customer_id = v_customer limit 1;
  insert into public.orders(order_type,payment_method,total,status,order_channel,payment_status,reservation_status)
  values('retiro','efectivo',0,'completed','pos','not_required','not_required') returning id into v_order_id;
  insert into public.promotion_redemptions(promotion_id,customer_id,order_id,discount_amount)
  values(v_promotion_id,v_customer,v_order_id,500);
  if (select status from public.campaign_coupon_issuances where campaign_id = v_campaign and customer_id = v_customer) <> 'redeemed' then raise exception 'Campaign coupon redemption was not recorded'; end if;
  delete from public.promotion_redemptions where order_id = v_order_id;
  if (select status from public.campaign_coupon_issuances where campaign_id = v_campaign and customer_id = v_customer) <> 'issued' then raise exception 'Campaign coupon reversal was not recorded'; end if;

  perform public.withdraw_customer_marketing_consent(v_customer,'hanami','regression_withdrawal');
  select public.preview_marketing_campaign(v_campaign)->>'recipientCount' into v_count;
  if v_count <> 0 then raise exception 'Withdrawn customer remained eligible'; end if;

  if (select count(*) from public.claim_email_outbox(10)) <> 1 then raise exception 'Outbox claim did not return one row'; end if;

  update public.loyalty_programs set active = false;
  insert into public.loyalty_programs(id,name,qualifying_purchases,qualifying_amount,reward_description,active)
  values(v_loyalty_program,'CRM loyalty regression',1,5000,'Producto de prueba',true)
  on conflict (id) do update set qualifying_purchases=excluded.qualifying_purchases, qualifying_amount=excluded.qualifying_amount, active=true, updated_at=now();
  insert into public.orders(order_type,payment_method,total,status,order_channel,payment_status,reservation_status)
  values('retiro','efectivo',4000,'completed','pos','not_required','not_required') returning id into v_loyalty_order;
  update public.orders set customer_id = v_customer where id = v_loyalty_order;
  v_loyalty_result := public.accrue_loyalty_for_order(v_loyalty_order);
  if coalesce((v_loyalty_result->>'accrued')::boolean,true) then raise exception 'Below-threshold loyalty purchase accrued'; end if;
  update public.orders set total=5000 where id=v_loyalty_order;
  v_loyalty_result := public.accrue_loyalty_for_order(v_loyalty_order);
  if coalesce((v_loyalty_result->>'accrued')::boolean,false) is distinct from true then raise exception 'Qualifying loyalty purchase did not accrue'; end if;
  v_loyalty_result := public.accrue_loyalty_for_order(v_loyalty_order);
  if coalesce((v_loyalty_result->>'duplicate')::boolean,false) is distinct from true then raise exception 'Duplicate loyalty accrual was not rejected'; end if;
  v_loyalty_result := public.redeem_loyalty_reward('99999999-9999-4999-8999-999999999991'::uuid,'crm-loyalty-redemption-key');
  if coalesce((v_loyalty_result->>'redeemed')::boolean,false) is distinct from true then raise exception 'Loyalty redemption failed'; end if;
  v_loyalty_result := public.redeem_loyalty_reward('99999999-9999-4999-8999-999999999991'::uuid,'crm-loyalty-redemption-key');
  if coalesce((v_loyalty_result->>'duplicate')::boolean,false) is distinct from true then raise exception 'Duplicate loyalty redemption was not idempotent'; end if;

  raise notice 'CRM marketing consent, coupon isolation, idempotency and outbox tests passed';
end
$test$;
