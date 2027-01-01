insert into auth.users(id,email) values
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','security-admin-one@hanami.test'),
 ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','security-admin-two@hanami.test') on conflict do nothing;
insert into public.admin_users(user_id,role,active) values
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','admin',true),
 ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','admin',true)
 on conflict (user_id) do update set role='admin',active=true;
