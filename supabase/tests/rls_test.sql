-- Access-rule tests for people, the catalogue, photos and Digitell admins.
-- Run after supabase_stub.sql, the migrations and seed.sql. Rolled back at the end.
\set ON_ERROR_STOP on
begin;

-- a = customer Alice, b = customer Bob, c = catalogue admin, d = Digitell admin, n = no links
insert into auth.users (id, email, phone, phone_confirmed_at, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'alice@example.com', null, null, '{"full_name":"Alice","locale":"hi"}'),
  ('00000000-0000-0000-0000-00000000000b', 'bob@example.com', '919876543210', now(), '{"name":"Bob","customer_type":"government"}'),
  ('00000000-0000-0000-0000-00000000000e', 'eve@example.com', null, null, '{"customer_type":"super_admin","locale":"fr"}'),
  ('00000000-0000-0000-0000-00000000000c', 'cat@example.com', null, null, '{}'),
  ('00000000-0000-0000-0000-00000000000d', 'root@example.com', null, null, '{}'),
  ('00000000-0000-0000-0000-0000000000f0', 'nobody@example.com', null, null, '{}');

\ir helpers.sql
select pg_temp.make_customer(pg_temp.dev(), '00000000-0000-0000-0000-00000000000a'),
       pg_temp.make_customer(pg_temp.dev(), '00000000-0000-0000-0000-00000000000b');
select pg_temp.make_staff(pg_temp.dev(), '00000000-0000-0000-0000-00000000000c', '{catalog_admin}');
insert into public.platform_admins (user_id) values ('00000000-0000-0000-0000-00000000000d');
insert into pg_temp.ids select 'bench', id from public.products where sku = 'FUR-RCC-BENCH';

select pg_temp.check((select full_name from public.profiles where id = '00000000-0000-0000-0000-00000000000a') = 'Alice',
  'signup creates a profile with the name from sign-in metadata');
select pg_temp.check((select full_name from public.profiles where id = '00000000-0000-0000-0000-00000000000b') = 'Bob',
  'Google-style "name" metadata is used too');
select pg_temp.check((select phone from public.profiles where id = '00000000-0000-0000-0000-00000000000b') = '+919876543210',
  'a phone sign-in number is stored as +91…');
select pg_temp.check((select locale from public.profiles where id = '00000000-0000-0000-0000-00000000000a') = 'hi',
  'the language chosen at sign-up is kept');
select pg_temp.check((select customer_type::text || locale from public.profiles where id = '00000000-0000-0000-0000-00000000000e') = 'individualen',
  'unexpected customer type and language fall back to safe defaults');
update auth.users set phone = '9123456789' where id = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check((select phone from public.profiles where id = '00000000-0000-0000-0000-00000000000a') = '+919123456789',
  'a changed sign-in phone reaches the profile');
select pg_temp.check(public.normalize_phone('098765 43210') = '+919876543210' and public.normalize_phone('+44 7700 900123') = '+447700900123'
  and public.normalize_phone('12345') is null, 'phone numbers are normalised');

-- ---------------------------------------------------------------- anonymous
set local role anon;
do $$ begin
  perform count(*) from public.products;
  raise exception 'FAILED: anonymous visitor read the catalogue';
exception when insufficient_privilege then raise notice 'ok - signed-out visitors cannot read any catalogue';
end $$;
do $$ begin
  perform count(*) from public.profiles;
  raise exception 'FAILED: anonymous visitor read profiles';
exception when insufficient_privilege then raise notice 'ok - anonymous visitors cannot read profiles';
end $$;
reset role;

-- ---------------------------------------------------------------- someone with no links
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000f0';
select pg_temp.check((select count(*) from public.products) = 0, 'a person no business onboarded sees no products');
select pg_temp.check((select count(*) from public.businesses) = 0, 'and no businesses');
select pg_temp.check((select count(*) from public.profiles) = 1, 'and only their own profile');
select pg_temp.check(pg_temp.error_code(format('select public.catalog_sync(%L)', pg_temp.dev())) = 'catalog.not_allowed',
  'catalogue sync is refused without a link');
select pg_temp.check(pg_temp.error_code(format($q$select public.submit_enquiry('{"contact_person":"N","phone":"1"}',
  '[{"product_id":"%s","quantity":1}]')$q$, pg_temp.id('bench'))) = 'enquiry.not_customer',
  'an enquiry from someone no business onboarded is refused');
reset role;

-- ---------------------------------------------------------------- Alice (customer)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check((select count(*) from public.products) = 10, 'a customer sees the business''s 10 published products');
select pg_temp.check((select count(*) from public.profiles) = 1, 'a customer sees only their own profile');
select pg_temp.check((select count(*) from public.businesses) = 1, 'a customer sees the business they buy from');
select pg_temp.check(not public.is_business_staff(pg_temp.dev()), 'a customer is not staff');
select pg_temp.check((select count(*) from public.business_customers) = 0, 'a customer cannot read the business''s notes on customers');

update public.profiles set full_name = 'Alice B', locale = 'en' where id = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check((select full_name from public.profiles) = 'Alice B', 'a customer can edit their own name and language');

do $$ begin
  update public.profiles set status = 'disabled' where id = auth.uid();
  raise exception 'FAILED: customer changed own account status';
exception when insufficient_privilege then raise notice 'ok - a customer cannot change their account status';
end $$;
do $$ declare n int; begin
  update public.products set listed_price = 1 where sku = 'FUR-RCC-BENCH';
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAILED: customer changed a price'; end if;
  raise notice 'ok - a customer cannot change catalogue prices';
end $$;
select pg_temp.check(pg_temp.fails($q$insert into public.business_members (business_id, user_id, roles)
  values ('d0000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-00000000000a', '{admin}')$q$),
  'a customer cannot make themselves staff');
select pg_temp.check(pg_temp.fails($q$insert into public.business_customers (business_id, user_id, source)
  values ('d0000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-00000000000b', 'invite')$q$),
  'a customer cannot create customer links');
select pg_temp.check(pg_temp.fails($q$update public.businesses set status = 'active'$q$)
  and (select count(*) from public.businesses where name = 'DEV Group') = 1, 'a customer cannot change the business');

insert into public.organizations (business_id, name, type, gstin)
  values (pg_temp.dev(), 'Acme Infra Pvt Ltd', 'business', '29ABCDE1234F1Z5');
select pg_temp.check((select role from public.organization_members where user_id = auth.uid()) = 'owner',
  'creating an organization makes you its owner');
insert into public.addresses (user_id, line1, city, state, pincode)
  values (auth.uid(), '12 MG Road', 'Bengaluru', 'Karnataka', '560001');
select pg_temp.check(pg_temp.fails(format($q$insert into public.organization_members (organization_id, user_id)
  values ((select id from public.organizations limit 1), %L)$q$, '00000000-0000-0000-0000-0000000000f0')),
  'only customers of the business can be added to a buyer organization');
reset role;

-- ---------------------------------------------------------------- Bob (other customer)
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000b';
select pg_temp.check((select count(*) from public.organizations) = 0, 'a customer cannot see another customer''s organization');
select pg_temp.check((select count(*) from public.addresses) = 0, 'a customer cannot see another customer''s addresses');
select pg_temp.check((select count(*) from public.audit_logs) = 0, 'a customer cannot read the audit log');
reset role;

-- ---------------------------------------------------------------- catalogue admin
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000c';
select pg_temp.check(public.is_business_staff(pg_temp.dev()), 'catalogue admin is staff of DEV Group');
select pg_temp.check((select count(*) from public.profiles) >= 3, 'staff see the business''s customers and colleagues');
select pg_temp.check((select count(*) from public.profiles where id = '00000000-0000-0000-0000-0000000000f0') = 0,
  'staff cannot see people who are not linked to their business');
select pg_temp.check((select count(*) from public.addresses) = 0, 'staff cannot see a customer''s saved addresses');
update public.products set listed_price = 2300 where sku = 'FUR-RCC-BENCH';
select pg_temp.check((select listed_price from public.products where sku = 'FUR-RCC-BENCH') = 2300,
  'a catalogue admin can change a price');
insert into public.products (business_id, sku, name, category_id, status)
  select pg_temp.dev(), 'TEST-DRAFT', 'Draft item', id, 'draft' from public.categories where slug = 'services';
select pg_temp.check(pg_temp.fails($q$update public.products set business_id = gen_random_uuid() where sku = 'TEST-DRAFT'$q$),
  'a product cannot move to another business');
select pg_temp.check(pg_temp.fails($q$select public.set_member_roles('d0000000-0000-4000-8000-000000000001', auth.uid(), '{admin}')$q$),
  'a catalogue admin cannot grant roles');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check((select count(*) from public.products where sku = 'TEST-DRAFT') = 0, 'customers do not see draft products');
reset role;

-- ---------------------------------------------------------------- photo storage
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000c';
insert into storage.objects (bucket_id, name) values ('product-images', 'd0000000-0000-4000-8000-000000000001/p/1.jpg');
select pg_temp.check(true, 'a catalogue admin can upload a photo into their business''s folder');
select pg_temp.check(pg_temp.fails($q$insert into storage.objects (bucket_id, name) values ('product-images', 'products/x/1.jpg')$q$),
  'photos outside a business folder are refused');
select pg_temp.check(pg_temp.fails(format($q$insert into storage.objects (bucket_id, name) values ('product-images', '%s/p/1.jpg')$q$, gen_random_uuid())),
  'a catalogue admin cannot upload into another business''s folder');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check(pg_temp.fails($q$insert into storage.objects (bucket_id, name) values ('product-images', 'd0000000-0000-4000-8000-000000000001/p/evil.jpg')$q$),
  'customers cannot upload product photos');
delete from storage.objects where bucket_id = 'product-images';
reset role;
select pg_temp.check((select count(*) from storage.objects where bucket_id = 'product-images') = 1,
  'customers cannot delete product photos');

-- ---------------------------------------------------------------- Digitell admin
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000d';
select pg_temp.check((select count(*) from public.audit_logs where action = 'PRICE_CHANGED') = 1,
  'the price change was written to the audit log');
select pg_temp.check((select business_id from public.audit_logs where action = 'PRICE_CHANGED') = pg_temp.dev(),
  'against its business');
select pg_temp.check((select count(*) from public.businesses) = 1, 'Digitell sees every business');
select pg_temp.check((select count(*) from public.products) = 0, 'but not a business''s catalogue');
update public.profiles set status = 'disabled' where id = '00000000-0000-0000-0000-00000000000c';
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000c';
select pg_temp.check(not public.is_business_staff(pg_temp.dev()), 'a disabled account loses staff access');
reset role;

rollback;
