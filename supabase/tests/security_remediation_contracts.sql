-- Disposable database regression checks for the local security remediation migration.
do $tests$
declare
  admin_id uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  pos_id uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  location_id uuid := '10000000-0000-1000-8000-000000000001';
  other_location uuid := '10000000-0000-1000-8000-000000000002';
  result jsonb;
begin
  insert into auth.users(id,email) values(admin_id,'security-admin@hanami.test'),(pos_id,'security-pos@hanami.test') on conflict do nothing;
  insert into public.admin_users(user_id,role,active) values(admin_id,'admin',true),(pos_id,'pos',true) on conflict do update set role=excluded.role,active=true;
  insert into public.employee_locations(user_id,location_id) values(pos_id,location_id) on conflict do nothing;
  if not public.employee_can_access_location(admin_id, other_location) then raise exception 'admin location access denied'; end if;
  if not public.employee_can_access_location(pos_id, location_id) then raise exception 'assigned POS location denied'; end if;
  if public.employee_can_access_location(pos_id, other_location) then raise exception 'unassigned POS location allowed'; end if;
  result := public.create_pos_transaction(pos_id, '[{"product":{"id":"staging-mochi-001","name":"Mochi staging"},"quantity":1}]'::jsonb, 'efectivo', location_id, null, 'security-contract-key-001', 'fingerprint-a');
  if result->>'status' not in ('completed','failed') then raise exception 'unexpected POS transaction result: %', result; end if;
  begin
    perform public.create_pos_transaction(pos_id, '[]'::jsonb, 'efectivo', other_location, null, 'security-contract-key-002', 'fingerprint-b');
    raise exception 'unassigned POS transaction was accepted';
  exception when others then
    if sqlerrm = 'unassigned POS transaction was accepted' then raise; end if;
  end;
end
$tests$;
