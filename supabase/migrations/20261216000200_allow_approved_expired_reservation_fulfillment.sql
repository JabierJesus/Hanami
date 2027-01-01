-- An approved order with an unreleased reservation remains fulfillable even
-- after its original reservation deadline. The deadline blocks new payment
-- attempts and the expiration worker releases unpaid reservations, but it
-- must not block fulfillment of a payment already verified by Klap.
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
     and new.reservation_status='reserved' then
    new.reservation_status:='committed';
    new.reservation_committed_at:=coalesce(new.reservation_committed_at,now());
  end if;

  return new;
end
$function$;
