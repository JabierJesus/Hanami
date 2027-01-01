-- Phase 3D follow-up: normalize the order status for terminal late approvals.
-- This is additive and intentionally prepared but not applied to hosted staging.

begin;

create or replace function public.normalize_late_approved_order_status()
returns trigger
language plpgsql
security definer
set search_path=public,pg_catalog
as $function$
declare
  o public.orders%rowtype;
begin
  if new.status <> 'late_approved' or new.requires_reconciliation is not true then
    return new;
  end if;

  select * into o from public.orders where id=new.order_id for update;

  -- A second verified charge on an already approved order is retained as
  -- reconciliation evidence and must not cancel the still-fulfillable order.
  if not found or o.status <> 'pending'
     or o.payment_status in ('approved','late_approved','refunded') then
    return new;
  end if;

  -- Release only an uncommitted reservation. Approved/committed inventory is
  -- never restored by this normalization path.
  if o.reservation_status = 'reserved' then
    perform public.release_order_reservations(
      o.id,
      'late_payment_approval_terminal_order'
    );
  end if;

  update public.orders
  set status='cancelled'
  where id=o.id and status='pending';

  return new;
end
$function$;

drop trigger if exists payments_normalize_late_approval on public.payments;
create trigger payments_normalize_late_approval
after update of status on public.payments
for each row execute function public.normalize_late_approved_order_status();

revoke all on function public.normalize_late_approved_order_status() from public,anon,authenticated,service_role;

commit;
