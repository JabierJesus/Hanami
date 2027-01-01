-- Disposable database regression checks for the local security remediation migration.
do $tests$
declare
  admin_id uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  pos_id uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  location_id uuid := '10000000-0000-1000-8000-000000000001';
  other_location uuid := '10000000-0000-1000-8000-000000000002';
  result jsonb;
begin
  if not (select relrowsecurity from pg_class where oid = 'public.pos_transaction_attempts'::regclass) then raise exception 'POS attempts RLS disabled'; end if;
  if not (select relrowsecurity from pg_class where oid = 'public.employee_locations'::regclass) then raise exception 'employee locations RLS disabled'; end if;
  if not (select relrowsecurity from pg_class where oid = 'public.loyalty_events'::regclass) then raise exception 'loyalty events RLS disabled'; end if;
  if has_table_privilege('anon','public.pos_transaction_attempts','select') or has_table_privilege('authenticated','public.pos_transaction_attempts','select') then raise exception 'client can read POS attempts'; end if;
  if has_table_privilege('anon','public.employee_audit','select') or has_table_privilege('authenticated','public.employee_audit','select') then raise exception 'client can read employee audit'; end if;
  if has_function_privilege('anon','public.create_pos_transaction(uuid,jsonb,text,uuid,uuid,text,text)','execute') or has_function_privilege('authenticated','public.create_pos_transaction(uuid,jsonb,text,uuid,uuid,text,text)','execute') then raise exception 'client can execute POS transaction contract'; end if;
  if not has_function_privilege('service_role','public.create_pos_transaction(uuid,jsonb,text,uuid,uuid,text,text)','execute') then raise exception 'service role cannot execute POS transaction contract'; end if;
  if has_function_privilege('anon','public.update_employee_membership(uuid,uuid,text,boolean,uuid[])','execute') or has_function_privilege('authenticated','public.update_employee_membership(uuid,uuid,text,boolean,uuid[])','execute') then raise exception 'client can execute employee mutation contract'; end if;
  insert into auth.users(id,email) values(admin_id,'security-admin@hanami.test'),(pos_id,'security-pos@hanami.test') on conflict do nothing;
  insert into public.admin_users(user_id,role,active) values(admin_id,'admin',true),(pos_id,'pos',true) on conflict (user_id) do update set role=excluded.role,active=true;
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
