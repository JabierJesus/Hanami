-- CRM, consent, marketing campaigns and email outbox.
-- Additive migration. Apply locally/disposably first; do not apply to hosted
-- databases from this change set.

create table if not exists public.customer_brand_consents (
  customer_id uuid not null references public.customers(id) on delete cascade,
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  marketing_consent boolean not null default false,
  source text not null,
  consented_at timestamptz,
  withdrawn_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (customer_id, brand_id)
);

create table if not exists public.customer_consent_events (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid references public.customers(id) on delete set null,
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  consent_type text not null check (consent_type in ('marketing')),
  consented boolean not null,
  source text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

insert into public.customer_brand_consents (
  customer_id, brand_id, marketing_consent, source, consented_at, updated_at
)
select id, 'hanami', marketing_consent, 'legacy_customer_record',
       marketing_consent_at, coalesce(marketing_consent_at, created_at)
from public.customers
where marketing_consent = true
on conflict (customer_id, brand_id) do nothing;

create table if not exists public.marketing_campaigns (
  id uuid primary key default gen_random_uuid(),
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  name text not null check (length(trim(name)) between 1 and 160),
  subject text not null check (length(trim(subject)) between 1 and 240),
  template_key text not null default 'promotional_newsletter',
  template_html text not null,
  template_text text not null,
  segment jsonb not null default '{}'::jsonb,
  coupon_config jsonb,
  status text not null default 'draft' check (status in ('draft', 'scheduled', 'sending', 'completed', 'cancelled', 'failed')),
  scheduled_at timestamptz,
  timezone text not null default 'America/Santiago',
  max_recipients integer not null default 1000 check (max_recipients between 1 and 10000),
  recipient_count integer not null default 0 check (recipient_count >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  started_at timestamptz,
  completed_at timestamptz,
  failure_reason text
);

alter table public.promotions add column if not exists brand_id text;
alter table public.promotions add column if not exists free_product_id text;
alter table public.promotions add column if not exists campaign_id uuid;

do $$
begin
  if exists (
    select 1 from pg_constraint
    where conrelid = 'public.promotions'::regclass
      and conname = 'promotions_type_check'
  ) then
    alter table public.promotions drop constraint promotions_type_check;
  end if;
  alter table public.promotions add constraint promotions_type_check
    check (type = any (array['percentage','fixed','2x1','3x2','quantity','combo','free_product']));
exception when duplicate_object then null;
end $$;

alter table public.promotions add constraint promotions_brand_check
  check (brand_id is null or brand_id in ('hanami', 'mirador'));

create table if not exists public.campaign_coupon_issuances (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.marketing_campaigns(id) on delete cascade,
  customer_id uuid not null references public.customers(id) on delete cascade,
  promotion_id uuid not null references public.promotions(id) on delete restrict,
  coupon_code text not null unique,
  event_key text not null default '',
  status text not null default 'issued' check (status in ('issued', 'redeemed', 'expired', 'cancelled')),
  issued_at timestamptz not null default now(),
  redeemed_at timestamptz,
  unique (campaign_id, customer_id, event_key)
);

alter table public.campaign_coupon_issuances drop constraint if exists campaign_coupon_issuances_campaign_id_customer_id_key;

alter table public.promotions
  add constraint promotions_campaign_fk
  foreign key (campaign_id) references public.marketing_campaigns(id) on delete set null;

create table if not exists public.marketing_campaign_recipients (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.marketing_campaigns(id) on delete cascade,
  customer_id uuid not null references public.customers(id) on delete cascade,
  email text not null,
  coupon_code text,
  event_key text not null default '',
  status text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'failed', 'suppressed', 'cancelled')),
  provider_message_id text,
  attempts integer not null default 0 check (attempts >= 0),
  last_error text,
  queued_at timestamptz not null default now(),
  sent_at timestamptz,
  unique (campaign_id, customer_id, event_key)
);

alter table public.marketing_campaign_recipients drop constraint if exists marketing_campaign_recipients_campaign_id_customer_id_key;

create table if not exists public.email_outbox (
  id uuid primary key default gen_random_uuid(),
  event_key text not null unique,
  kind text not null check (kind in ('transactional', 'marketing')),
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  customer_id uuid references public.customers(id) on delete set null,
  campaign_id uuid references public.marketing_campaigns(id) on delete set null,
  recipient_id uuid references public.marketing_campaign_recipients(id) on delete set null,
  to_email text not null,
  from_email text,
  subject text not null,
  template_html text not null,
  template_text text not null,
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'failed', 'suppressed')),
  attempts integer not null default 0 check (attempts between 0 and 5),
  next_attempt_at timestamptz not null default now(),
  provider_message_id text,
  last_error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz
);

create table if not exists public.marketing_unsubscribe_tokens (
  id uuid primary key default gen_random_uuid(),
  token_hash text not null unique,
  customer_id uuid not null references public.customers(id) on delete cascade,
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  campaign_id uuid references public.marketing_campaigns(id) on delete cascade,
  expires_at timestamptz not null default (now() + interval '180 days'),
  used_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.email_suppressions (
  id uuid primary key default gen_random_uuid(),
  email text not null,
  brand_id text check (brand_id is null or brand_id in ('hanami', 'mirador')),
  reason text not null check (reason in ('bounce', 'complaint', 'unsubscribe', 'manual')),
  source_event_id text,
  created_at timestamptz not null default now()
);

create table if not exists public.email_events (
  id uuid primary key default gen_random_uuid(),
  provider_event_id text not null unique,
  provider_email_id text,
  event_type text not null check (event_type in ('sent', 'delivered', 'opened', 'clicked', 'bounced', 'complained', 'unsubscribed', 'suppressed', 'failed')),
  email text,
  outbox_id uuid references public.email_outbox(id) on delete set null,
  campaign_id uuid references public.marketing_campaigns(id) on delete set null,
  payload jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists public.crm_automation_rules (
  id uuid primary key default gen_random_uuid(),
  brand_id text not null check (brand_id in ('hanami', 'mirador')),
  name text not null check (length(trim(name)) between 1 and 160),
  trigger_type text not null check (trigger_type in ('birthday', 'first_purchase', 'inactivity', 'vip_spend', 'loyalty_milestone')),
  campaign_id uuid not null references public.marketing_campaigns(id) on delete restrict,
  config jsonb not null default '{}'::jsonb,
  active boolean not null default false,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.crm_automation_runs (
  id uuid primary key default gen_random_uuid(),
  rule_id uuid not null references public.crm_automation_rules(id) on delete cascade,
  customer_id uuid not null references public.customers(id) on delete cascade,
  event_key text not null unique,
  campaign_id uuid not null references public.marketing_campaigns(id) on delete cascade,
  outbox_id uuid references public.email_outbox(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists customer_brand_consents_eligible_idx
  on public.customer_brand_consents (brand_id, marketing_consent, customer_id);
create index if not exists marketing_campaigns_status_schedule_idx
  on public.marketing_campaigns (status, scheduled_at);
create index if not exists email_outbox_dispatch_idx
  on public.email_outbox (status, next_attempt_at, kind);
create index if not exists email_events_campaign_idx
  on public.email_events (campaign_id, event_type);
create index if not exists email_suppressions_email_idx
  on public.email_suppressions (lower(email));
create unique index if not exists email_suppressions_unique_idx
  on public.email_suppressions (lower(email), coalesce(brand_id, '*'), reason);

create or replace function public.sync_campaign_coupon_redemption()
returns trigger
language plpgsql security definer set search_path = public, pg_catalog as $$
begin
  if tg_op = 'INSERT' then
    update public.campaign_coupon_issuances
    set status = 'redeemed', redeemed_at = coalesce(redeemed_at, now())
    where promotion_id = new.promotion_id
      and customer_id = new.customer_id
      and status = 'issued';
  elsif tg_op = 'DELETE' then
    update public.campaign_coupon_issuances
    set status = 'issued', redeemed_at = null
    where promotion_id = old.promotion_id
      and customer_id = old.customer_id
      and status = 'redeemed';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end; $$;
drop trigger if exists promotion_redemptions_campaign_coupon on public.promotion_redemptions;
create trigger promotion_redemptions_campaign_coupon
after insert or delete on public.promotion_redemptions
for each row execute function public.sync_campaign_coupon_redemption();
revoke all on function public.sync_campaign_coupon_redemption() from public, anon, authenticated;

alter table public.customer_brand_consents enable row level security;
alter table public.customer_consent_events enable row level security;
alter table public.marketing_campaigns enable row level security;
alter table public.campaign_coupon_issuances enable row level security;
alter table public.marketing_campaign_recipients enable row level security;
alter table public.email_outbox enable row level security;
alter table public.marketing_unsubscribe_tokens enable row level security;
alter table public.email_suppressions enable row level security;
alter table public.email_events enable row level security;
alter table public.crm_automation_rules enable row level security;
alter table public.crm_automation_runs enable row level security;

revoke all on public.customer_brand_consents, public.customer_consent_events,
  public.marketing_campaigns, public.campaign_coupon_issuances,
  public.marketing_campaign_recipients, public.email_outbox,
  public.marketing_unsubscribe_tokens, public.email_suppressions,
  public.email_events, public.crm_automation_rules, public.crm_automation_runs
from anon, authenticated;
grant all on public.customer_brand_consents, public.customer_consent_events,
  public.marketing_campaigns, public.campaign_coupon_issuances,
  public.marketing_campaign_recipients, public.email_outbox,
  public.marketing_unsubscribe_tokens, public.email_suppressions,
  public.email_events, public.crm_automation_rules, public.crm_automation_runs
to service_role;

create or replace function public.record_customer_marketing_consent(
  p_customer_id uuid,
  p_brand_id text,
  p_consented boolean,
  p_source text,
  p_metadata jsonb default '{}'::jsonb
) returns jsonb
language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_now timestamptz := now(); v_global boolean;
begin
  if p_brand_id not in ('hanami', 'mirador') or p_source is null or length(trim(p_source)) = 0 then
    raise exception 'invalid consent input';
  end if;
  if not exists (select 1 from customers where id = p_customer_id) then
    raise exception 'customer not found';
  end if;
  insert into customer_brand_consents(customer_id, brand_id, marketing_consent, source, consented_at, withdrawn_at, updated_at)
  values(p_customer_id, p_brand_id, p_consented, left(trim(p_source), 120), case when p_consented then v_now else null end, case when p_consented then null else v_now end, v_now)
  on conflict (customer_id, brand_id) do update set
    marketing_consent = excluded.marketing_consent,
    source = excluded.source,
    consented_at = case when excluded.marketing_consent then excluded.consented_at else customer_brand_consents.consented_at end,
    withdrawn_at = excluded.withdrawn_at,
    updated_at = excluded.updated_at;
  insert into customer_consent_events(customer_id, brand_id, consent_type, consented, source, metadata)
  values(p_customer_id, p_brand_id, 'marketing', p_consented, left(trim(p_source), 120), coalesce(p_metadata, '{}'::jsonb));
  select exists(select 1 from customer_brand_consents where customer_id = p_customer_id and marketing_consent) into v_global;
  update customers set marketing_consent = v_global,
    marketing_consent_at = case when v_global then coalesce(marketing_consent_at, v_now) else null end
  where id = p_customer_id;
  return jsonb_build_object('updated', true, 'brandId', p_brand_id, 'marketingConsent', p_consented);
end; $$;
revoke all on function public.record_customer_marketing_consent(uuid,text,boolean,text,jsonb) from public, anon, authenticated;
grant execute on function public.record_customer_marketing_consent(uuid,text,boolean,text,jsonb) to service_role;

create or replace function public.withdraw_customer_marketing_consent(
  p_customer_id uuid, p_brand_id text, p_source text default 'unsubscribe'
) returns jsonb
language sql security definer set search_path = public, pg_catalog as $$
  select public.record_customer_marketing_consent(p_customer_id, p_brand_id, false, p_source, '{}'::jsonb);
$$;
revoke all on function public.withdraw_customer_marketing_consent(uuid,text,text) from public, anon, authenticated;
grant execute on function public.withdraw_customer_marketing_consent(uuid,text,text) to service_role;

create or replace function public.preview_marketing_campaign(p_campaign_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_campaign marketing_campaigns%rowtype; v_count integer;
begin
  select * into v_campaign from marketing_campaigns where id = p_campaign_id;
  if not found then raise exception 'campaign not found'; end if;
  select count(*) into v_count from customers c
  join customer_brand_consents consent on consent.customer_id = c.id and consent.brand_id = v_campaign.brand_id and consent.marketing_consent
  where c.email is not null
    and not exists (select 1 from email_suppressions s where lower(s.email) = lower(c.email) and (s.brand_id is null or s.brand_id = v_campaign.brand_id))
    and (not (v_campaign.segment ? 'customerIds') or c.id::text in (select jsonb_array_elements_text(v_campaign.segment->'customerIds')))
    and (not (v_campaign.segment ? 'minPurchases') or (select count(*) from orders o where o.customer_id = c.id and o.status = 'completed' and coalesce(o.storefront_brand, 'hanami') = v_campaign.brand_id) >= (v_campaign.segment->>'minPurchases')::integer)
    and (not (v_campaign.segment ? 'minSpend') or (select coalesce(sum(o.total), 0) from orders o where o.customer_id = c.id and o.status = 'completed' and coalesce(o.storefront_brand, 'hanami') = v_campaign.brand_id) >= (v_campaign.segment->>'minSpend')::integer)
    and (not (v_campaign.segment ? 'inactiveDays') or not exists (select 1 from orders o where o.customer_id = c.id and o.status = 'completed' and coalesce(o.storefront_brand, 'hanami') = v_campaign.brand_id and o.created_at >= now() - make_interval(days => (v_campaign.segment->>'inactiveDays')::integer)))
    and (not (v_campaign.segment ? 'birthdayMonth') or extract(month from c.birthday) = (v_campaign.segment->>'birthdayMonth')::integer);
  return jsonb_build_object('campaignId', p_campaign_id, 'recipientCount', least(v_count, v_campaign.max_recipients), 'marketingConsentRequired', true);
end; $$;
revoke all on function public.preview_marketing_campaign(uuid) from public, anon, authenticated;
grant execute on function public.preview_marketing_campaign(uuid) to service_role;

create or replace function public.issue_campaign_coupon(p_campaign_id uuid, p_customer_id uuid)
returns text language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_campaign marketing_campaigns%rowtype; v_config jsonb; v_existing text; v_code text; v_promotion uuid; v_type text; v_value integer; v_free_product text;
begin
  select * into v_campaign from marketing_campaigns where id = p_campaign_id for update;
  if not found then raise exception 'campaign not found'; end if;
  v_config := v_campaign.coupon_config;
  if v_config is null or jsonb_typeof(v_config) <> 'object' then return null; end if;
  select coupon_code into v_existing from campaign_coupon_issuances where campaign_id = p_campaign_id and customer_id = p_customer_id;
  if found then return v_existing; end if;
  v_type := v_config->>'type';
  if v_type not in ('percentage', 'fixed', 'free_product') then raise exception 'invalid coupon type'; end if;
  v_value := nullif(v_config->>'discountValue', '')::integer;
  v_free_product := nullif(v_config->>'freeProductId', '');
  if v_type = 'percentage' and (v_value is null or v_value < 1 or v_value > 100) then raise exception 'invalid percentage coupon'; end if;
  if v_type = 'fixed' and (v_value is null or v_value < 1) then raise exception 'invalid fixed coupon'; end if;
  if v_type = 'free_product' and (v_free_product is null or not exists(select 1 from products where id = v_free_product and active)) then raise exception 'invalid free product'; end if;
  v_code := upper(left(v_campaign.brand_id, 1)) || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
  insert into promotions(code, name, type, discount_value, minimum_purchase, max_discount, starts_at, expires_at, usage_limit, one_per_customer, automatic, active, location_id, channel, description, brand_id, free_product_id, campaign_id)
  values(v_code, v_campaign.name, v_type, case when v_type = 'free_product' then null else v_value end, coalesce(nullif(v_config->>'minimumPurchase','')::integer, 0), nullif(v_config->>'maxDiscount','')::integer, now(), nullif(v_config->>'expiresAt','')::timestamptz, 1, true, false, true, nullif(v_config->>'locationId','')::uuid, coalesce(nullif(v_config->>'channel',''), 'both'), 'Customer-specific campaign coupon', v_campaign.brand_id, v_free_product, p_campaign_id)
  returning id into v_promotion;
  insert into promotion_customers(promotion_id, customer_id) values(v_promotion, p_customer_id);
  insert into campaign_coupon_issuances(campaign_id, customer_id, promotion_id, coupon_code) values(p_campaign_id, p_customer_id, v_promotion, v_code);
  return v_code;
end; $$;
revoke all on function public.issue_campaign_coupon(uuid,uuid) from public, anon, authenticated;
grant execute on function public.issue_campaign_coupon(uuid,uuid) to service_role;

create or replace function public.issue_campaign_coupon_event(p_campaign_id uuid, p_customer_id uuid, p_event_key text)
returns text language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_campaign marketing_campaigns%rowtype; v_config jsonb; v_existing text; v_code text; v_promotion uuid; v_type text; v_value integer; v_free_product text;
begin
  select * into v_campaign from marketing_campaigns where id = p_campaign_id for update;
  if not found then raise exception 'campaign not found'; end if;
  select coupon_code into v_existing from campaign_coupon_issuances where campaign_id = p_campaign_id and customer_id = p_customer_id and event_key = p_event_key;
  if found then return v_existing; end if;
  v_config := v_campaign.coupon_config;
  if v_config is null or jsonb_typeof(v_config) <> 'object' then return null; end if;
  v_type := v_config->>'type';
  if v_type not in ('percentage', 'fixed', 'free_product') then raise exception 'invalid coupon type'; end if;
  v_value := nullif(v_config->>'discountValue', '')::integer;
  v_free_product := nullif(v_config->>'freeProductId', '');
  if v_type = 'percentage' and (v_value is null or v_value < 1 or v_value > 100) then raise exception 'invalid percentage coupon'; end if;
  if v_type = 'fixed' and (v_value is null or v_value < 1) then raise exception 'invalid fixed coupon'; end if;
  if v_type = 'free_product' and (v_free_product is null or not exists(select 1 from products where id = v_free_product and active)) then raise exception 'invalid free product'; end if;
  v_code := upper(left(v_campaign.brand_id, 1)) || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
  insert into promotions(code, name, type, discount_value, minimum_purchase, max_discount, starts_at, expires_at, usage_limit, one_per_customer, automatic, active, location_id, channel, description, brand_id, free_product_id, campaign_id)
  values(v_code, v_campaign.name, v_type, case when v_type = 'free_product' then null else v_value end, coalesce(nullif(v_config->>'minimumPurchase','')::integer, 0), nullif(v_config->>'maxDiscount','')::integer, now(), nullif(v_config->>'expiresAt','')::timestamptz, 1, true, false, true, nullif(v_config->>'locationId','')::uuid, coalesce(nullif(v_config->>'channel',''), 'both'), 'Customer-specific campaign coupon', v_campaign.brand_id, v_free_product, p_campaign_id)
  returning id into v_promotion;
  insert into promotion_customers(promotion_id, customer_id) values(v_promotion, p_customer_id);
  insert into campaign_coupon_issuances(campaign_id, customer_id, promotion_id, coupon_code, event_key) values(p_campaign_id, p_customer_id, v_promotion, v_code, p_event_key);
  return v_code;
end; $$;
revoke all on function public.issue_campaign_coupon_event(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.issue_campaign_coupon_event(uuid,uuid,text) to service_role;

create or replace function public.enqueue_marketing_recipient_for_event(
  p_campaign_id uuid, p_customer_id uuid, p_public_base_url text, p_event_key text
) returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_campaign marketing_campaigns%rowtype; v_customer customers%rowtype; v_token text; v_coupon text; v_recipient_id uuid;
begin
  if p_event_key is null or length(trim(p_event_key)) < 8 or length(p_event_key) > 240 then raise exception 'invalid automation event key'; end if;
  select * into v_campaign from marketing_campaigns where id = p_campaign_id;
  if not found then raise exception 'campaign not found'; end if;
  select c.* into v_customer from customers c join customer_brand_consents consent on consent.customer_id = c.id and consent.brand_id = v_campaign.brand_id and consent.marketing_consent where c.id = p_customer_id and c.email is not null and not exists(select 1 from email_suppressions s where lower(s.email) = lower(c.email) and (s.brand_id is null or s.brand_id = v_campaign.brand_id));
  if not found then return jsonb_build_object('queued', false, 'suppressed', true); end if;
  if exists(select 1 from email_outbox where event_key = p_event_key) then return jsonb_build_object('queued', false, 'duplicate', true); end if;
  v_coupon := public.issue_campaign_coupon_event(p_campaign_id, p_customer_id, p_event_key);
  v_token := encode(gen_random_bytes(32), 'hex');
  insert into marketing_unsubscribe_tokens(token_hash, customer_id, brand_id, campaign_id) values(encode(digest(v_token, 'sha256'), 'hex'), p_customer_id, v_campaign.brand_id, p_campaign_id);
  insert into marketing_campaign_recipients(campaign_id, customer_id, email, coupon_code, event_key) values(p_campaign_id, p_customer_id, lower(trim(v_customer.email)), v_coupon, p_event_key) returning id into v_recipient_id;
  insert into email_outbox(event_key, kind, brand_id, customer_id, campaign_id, recipient_id, to_email, subject, template_html, template_text, payload)
  values(p_event_key, 'marketing', v_campaign.brand_id, p_customer_id, p_campaign_id, v_recipient_id, lower(trim(v_customer.email)), v_campaign.subject, v_campaign.template_html, v_campaign.template_text, jsonb_build_object('customerName', v_customer.name, 'couponCode', v_coupon, 'unsubscribeUrl', trim(trailing '/' from p_public_base_url) || '/marketing/unsubscribe?token=' || v_token));
  return jsonb_build_object('queued', true, 'recipientId', v_recipient_id);
end; $$;
revoke all on function public.enqueue_marketing_recipient_for_event(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.enqueue_marketing_recipient_for_event(uuid,uuid,text,text) to service_role;

create or replace function public.enqueue_marketing_campaign(p_campaign_id uuid, p_public_base_url text)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_campaign marketing_campaigns%rowtype; v_customer customers%rowtype; v_recipient_id uuid; v_token text; v_coupon text; v_inserted integer := 0; v_existing integer;
begin
  if p_public_base_url is null or p_public_base_url !~ '^https://|^http://(localhost|127\\.0\\.0\\.1)' then raise exception 'invalid campaign base url'; end if;
  select * into v_campaign from marketing_campaigns where id = p_campaign_id for update;
  if not found then raise exception 'campaign not found'; end if;
  if v_campaign.status in ('cancelled', 'completed') then return jsonb_build_object('queued', 0, 'status', v_campaign.status); end if;
  if v_campaign.scheduled_at is not null and v_campaign.scheduled_at > now() then return jsonb_build_object('queued', 0, 'status', 'scheduled'); end if;
  for v_customer in
    select c.* from customers c
    join customer_brand_consents consent on consent.customer_id = c.id and consent.brand_id = v_campaign.brand_id and consent.marketing_consent
    where c.email is not null
      and not exists (select 1 from email_suppressions s where lower(s.email) = lower(c.email) and (s.brand_id is null or s.brand_id = v_campaign.brand_id))
      and (not (v_campaign.segment ? 'customerIds') or c.id::text in (select jsonb_array_elements_text(v_campaign.segment->'customerIds')))
      and (not (v_campaign.segment ? 'minPurchases') or (select count(*) from orders o where o.customer_id = c.id and o.status = 'completed' and coalesce(o.storefront_brand, 'hanami') = v_campaign.brand_id) >= (v_campaign.segment->>'minPurchases')::integer)
      and (not (v_campaign.segment ? 'minSpend') or (select coalesce(sum(o.total), 0) from orders o where o.customer_id = c.id and o.status = 'completed' and coalesce(o.storefront_brand, 'hanami') = v_campaign.brand_id) >= (v_campaign.segment->>'minSpend')::integer)
      and (not (v_campaign.segment ? 'inactiveDays') or not exists (select 1 from orders o where o.customer_id = c.id and o.status = 'completed' and coalesce(o.storefront_brand, 'hanami') = v_campaign.brand_id and o.created_at >= now() - make_interval(days => (v_campaign.segment->>'inactiveDays')::integer)))
      and (not (v_campaign.segment ? 'birthdayMonth') or extract(month from c.birthday) = (v_campaign.segment->>'birthdayMonth')::integer)
    order by c.created_at, c.id
    limit v_campaign.max_recipients
  loop
    if exists(select 1 from marketing_campaign_recipients where campaign_id = p_campaign_id and customer_id = v_customer.id) then continue; end if;
    v_coupon := public.issue_campaign_coupon(p_campaign_id, v_customer.id);
    v_token := encode(gen_random_bytes(32), 'hex');
    insert into marketing_unsubscribe_tokens(token_hash, customer_id, brand_id, campaign_id)
    values(encode(digest(v_token, 'sha256'), 'hex'), v_customer.id, v_campaign.brand_id, p_campaign_id);
    insert into marketing_campaign_recipients(campaign_id, customer_id, email, coupon_code)
    values(p_campaign_id, v_customer.id, lower(trim(v_customer.email)), v_coupon)
    returning id into v_recipient_id;
    insert into email_outbox(event_key, kind, brand_id, customer_id, campaign_id, recipient_id, to_email, subject, template_html, template_text, payload)
    values('campaign:' || p_campaign_id::text || ':customer:' || v_customer.id::text, 'marketing', v_campaign.brand_id, v_customer.id, p_campaign_id, v_recipient_id, lower(trim(v_customer.email)), v_campaign.subject, v_campaign.template_html, v_campaign.template_text,
      jsonb_build_object('customerName', v_customer.name, 'couponCode', v_coupon, 'unsubscribeUrl', trim(trailing '/' from p_public_base_url) || '/marketing/unsubscribe?token=' || v_token));
    v_inserted := v_inserted + 1;
  end loop;
  update marketing_campaigns set status = case when v_inserted = 0 then 'completed' else 'sending' end, recipient_count = recipient_count + v_inserted, started_at = coalesce(started_at, now()), updated_at = now(), completed_at = case when v_inserted = 0 then now() else null end where id = p_campaign_id;
  select count(*) into v_existing from marketing_campaign_recipients where campaign_id = p_campaign_id;
  return jsonb_build_object('queued', v_inserted, 'recipientCount', v_existing, 'status', case when v_inserted = 0 then 'completed' else 'sending' end);
end; $$;
revoke all on function public.enqueue_marketing_campaign(uuid,text) from public, anon, authenticated;
grant execute on function public.enqueue_marketing_campaign(uuid,text) to service_role;

create or replace function public.claim_email_outbox(p_limit integer default 25)
returns setof public.email_outbox
language plpgsql security definer set search_path = public, pg_catalog as $$
begin
  return query
  with candidates as (
    select id from public.email_outbox
    where status in ('queued', 'failed')
      and next_attempt_at <= now()
      and attempts < 5
    order by created_at, id
    for update skip locked
    limit greatest(1, least(coalesce(p_limit, 25), 50))
  )
  update public.email_outbox o
  set status = 'sending', attempts = o.attempts + 1
  from candidates c
  where o.id = c.id
  returning o.*;
end; $$;
revoke all on function public.claim_email_outbox(integer) from public, anon, authenticated;
grant execute on function public.claim_email_outbox(integer) to service_role;

create or replace function public.apply_promotion_for_brand(
  p_code text, p_cart jsonb, p_customer_id uuid, p_location_id uuid, p_channel text, p_brand_id text
) returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_brand text;
begin
  if p_brand_id not in ('hanami', 'mirador') then return jsonb_build_object('valid', false, 'error', 'Tienda no válida'); end if;
  if p_code is not null and trim(p_code) <> '' then
    select brand_id into v_brand from promotions where upper(code) = upper(trim(p_code)) limit 1;
    if v_brand is not null and v_brand <> p_brand_id then return jsonb_build_object('valid', false, 'error', 'Esta promoción no está disponible en esta tienda.'); end if;
  end if;
  return public.apply_promotion(p_code, p_cart, p_customer_id, p_location_id, p_channel);
end; $$;
revoke all on function public.apply_promotion_for_brand(text,jsonb,uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.apply_promotion_for_brand(text,jsonb,uuid,uuid,text,text) to service_role;

create or replace function public.apply_promotion(
  p_code text, p_cart jsonb, p_customer_id uuid, p_location_id uuid, p_channel text default 'online'
) returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare v_validation jsonb; v_promotion promotions%rowtype; v_promotion_id uuid; v_type text; v_subtotal integer := 0; v_discount integer := 0; v_item jsonb; v_product_id text; v_quantity integer; v_price integer;
begin
  if p_code is not null and trim(p_code) <> '' then
    v_validation := validate_promotion(p_code, p_customer_id, p_location_id, p_channel);
    if not coalesce((v_validation->>'valid')::boolean, false) then return v_validation; end if;
    v_promotion_id := (v_validation->'promotion'->>'id')::uuid;
  else
    select * into v_promotion from promotions where active and automatic and (starts_at is null or now() >= starts_at) and (expires_at is null or now() <= expires_at) and (channel = 'both' or channel = p_channel) and (location_id is null or location_id = p_location_id) order by created_at asc limit 1;
    if not found then return jsonb_build_object('valid', false, 'error', 'No hay promociones automáticas disponibles.'); end if;
    v_promotion_id := v_promotion.id;
  end if;
  select * into v_promotion from promotions where id = v_promotion_id;
  if not found then return jsonb_build_object('valid', false, 'error', 'Promoción no encontrada.'); end if;
  v_type := v_promotion.type;
  for v_item in select * from jsonb_array_elements(p_cart) loop
    v_product_id := v_item->'product'->>'id';
    v_quantity := (v_item->>'quantity')::integer;
    if v_quantity is null or v_quantity <= 0 then raise exception 'Cantidad inválida'; end if;
    select price into v_price from products where id = v_product_id and active;
    if not found then raise exception 'Producto no existe o no está activo'; end if;
    v_subtotal := v_subtotal + (v_price * v_quantity);
  end loop;
  if v_subtotal < coalesce(v_promotion.minimum_purchase, 0) then return jsonb_build_object('valid', false, 'error', 'El pedido no alcanza el mínimo requerido para esta promoción.', 'subtotal', v_subtotal); end if;
  if v_type in ('percentage', 'fixed') then v_discount := calculate_promotion_discount(v_promotion.id, v_subtotal);
  elsif v_type in ('2x1', '3x2', 'quantity') then v_discount := calculate_quantity_discount(v_promotion.id, p_cart);
  elsif v_type = 'combo' then v_discount := calculate_combo_discount(v_promotion.id, p_cart);
  elsif v_type = 'free_product' then
    select price into v_price from products where id = v_promotion.free_product_id and active;
    if v_price is null or not exists(select 1 from jsonb_array_elements(p_cart) item where item->'product'->>'id' = v_promotion.free_product_id and (item->>'quantity')::integer > 0) then return jsonb_build_object('valid', false, 'error', 'Agrega el producto de recompensa al pedido.'); end if;
    v_discount := v_price;
  else return jsonb_build_object('valid', false, 'error', 'Tipo de promoción no soportado.'); end if;
  if v_discount <= 0 then return jsonb_build_object('valid', false, 'error', 'El pedido no cumple las condiciones de esta promoción.'); end if;
  return jsonb_build_object('valid', true, 'promotion', jsonb_build_object('id', v_promotion.id, 'code', v_promotion.code, 'name', v_promotion.name, 'type', v_promotion.type, 'discountValue', v_promotion.discount_value, 'minimumPurchase', v_promotion.minimum_purchase, 'maxDiscount', v_promotion.max_discount, 'freeProductId', v_promotion.free_product_id), 'subtotal', v_subtotal, 'discount', least(v_discount, v_subtotal), 'total', greatest(v_subtotal - v_discount, 0));
end; $$;
revoke all on function public.apply_promotion(text,jsonb,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.apply_promotion(text,jsonb,uuid,uuid,text) to service_role;

create or replace function public.create_online_order_for_brand(
  p_cart jsonb,
  p_total integer,
  p_payment_method text,
  p_location_id uuid,
  p_customer_id uuid default null,
  p_order_type text default 'retiro',
  p_order_time text default null,
  p_promotion_code text default null,
  p_idempotency_key text default null,
  p_request_fingerprint text default null,
  p_storefront_brand text default 'hanami',
  p_reservation_expires_at timestamptz default null
) returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare item jsonb; product_id_value text; result jsonb; v_promotion_brand text;
begin
  if p_storefront_brand not in ('hanami', 'mirador') then raise exception 'Invalid storefront brand'; end if;
  for item in select * from jsonb_array_elements(p_cart) loop
    product_id_value := item->'product'->>'id';
    if not exists (select 1 from public.product_brand_visibility v where v.product_id = product_id_value and v.brand_id = p_storefront_brand) then raise exception 'Product is not available on this storefront'; end if;
  end loop;
  if p_promotion_code is not null and trim(p_promotion_code) <> '' then
    select brand_id into v_promotion_brand from public.promotions where upper(code) = upper(trim(p_promotion_code)) limit 1;
    if v_promotion_brand is not null and v_promotion_brand <> p_storefront_brand then raise exception 'Promotion is not available on this storefront'; end if;
  end if;
  result := public.create_online_order(p_cart, p_total, p_payment_method, p_location_id, p_customer_id, p_order_type, p_order_time, p_promotion_code, p_idempotency_key, p_request_fingerprint, p_reservation_expires_at);
  update public.orders set storefront_brand = p_storefront_brand where id = (result->>'orderId')::uuid;
  return result;
end; $$;
revoke all on function public.create_online_order_for_brand(jsonb,integer,text,uuid,uuid,text,text,text,text,text,text,timestamptz) from public, anon, authenticated;
grant execute on function public.create_online_order_for_brand(jsonb,integer,text,uuid,uuid,text,text,text,text,text,text,timestamptz) to service_role;

commit;
