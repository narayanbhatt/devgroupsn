-- How businesses, staff and customers get on Digitell. Rolled back at the end.
\set ON_ERROR_STOP on
begin;

-- o = Omkar, who registers a shop; s = his new staff member; d = Digitell admin
-- p = Priya, invited as a customer; q = a stranger; r = Ravi, joins by QR code
insert into auth.users (id, email, phone, email_confirmed_at, phone_confirmed_at, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000b0', 'omkar@example.com', '919000000001', now(), now(), '{"full_name":"Omkar"}'),
  ('00000000-0000-0000-0000-0000000000b1', 'sita@example.com', '919000000002', now(), now(), '{"full_name":"Sita"}'),
  ('00000000-0000-0000-0000-0000000000dd', 'root@example.com', null, now(), null, '{}'),
  ('00000000-0000-0000-0000-0000000000c1', 'priya@example.com', '919000000003', now(), now(), '{"full_name":"Priya","locale":"hi"}'),
  ('00000000-0000-0000-0000-0000000000c2', 'stranger@example.com', '919000000004', now(), now(), '{"full_name":"Q"}'),
  ('00000000-0000-0000-0000-0000000000c3', 'ravi@example.com', '919000000005', now(), now(), '{"full_name":"Ravi"}');
\ir helpers.sql
insert into public.platform_admins (user_id) values ('00000000-0000-0000-0000-0000000000dd');

-- ------------------------------------------------------------ Omkar applies
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b0';
select pg_temp.check(pg_temp.error_code($q$select public.apply_for_business('{"name":"X","gstin":"bad"}')$q$) = 'business.name_required',
  'a business needs a name');
select pg_temp.check(pg_temp.error_code($q$select public.apply_for_business('{"name":"Omkar Hardware","gstin":"bad"}')$q$) = 'business.invalid_details',
  'a wrong GSTIN is refused with a clear code');
insert into pg_temp.ids values ('shop', public.apply_for_business(
  '{"name":"Omkar Hardware","legal_name":"Omkar Hardware Stores","phone":"09000000001","city":"Basti","state":"Uttar Pradesh",
    "pincode":"272001","gstin":"09ABCDE1234F1Z5","pan":"ABCDE1234F","registration_type":"proprietorship","default_locale":"hi"}'));
select pg_temp.check((select status = 'applied' and owner_id = auth.uid() and phone = '+919000000001' from public.businesses where id = pg_temp.id('shop')),
  'applying creates the business in review, with the applicant as owner');
select pg_temp.check((select 'admin' = any (roles) from public.business_members where business_id = pg_temp.id('shop') and user_id = auth.uid()),
  'the owner is a member of staff with every permission');
select pg_temp.check((select pan from public.business_kyc where business_id = pg_temp.id('shop')) = 'ABCDE1234F', 'the owner sees their PAN');
select pg_temp.check(pg_temp.error_code(format('select public.invite_customer(%L, %L)', pg_temp.id('shop'), '9000000003')) = 'business.not_active',
  'customers cannot be invited before Digitell approves the business');
-- Staff can be invited while the application is reviewed.
insert into pg_temp.ids values ('staff_inv', public.invite_staff(pg_temp.id('shop'), '90000 00002', '{order_manager,catalog_admin}', 'Sita'));
update public.businesses set brand_color = '#1D3A6B', description = 'Cement, steel and pipes' where id = pg_temp.id('shop');
select pg_temp.check(pg_temp.fails(format($q$update public.businesses set status = 'active' where id = %L$q$, pg_temp.id('shop'))),
  'an owner cannot approve their own business');
select pg_temp.check(pg_temp.fails(format('select public.review_business(%L, %L)', pg_temp.id('shop'), 'approve')),
  'only Digitell reviews businesses');
reset role;

-- ------------------------------------------------------------ Digitell reviews
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000dd';
select pg_temp.check((select count(*) from public.businesses where status = 'applied') = 1, 'Digitell sees the application');
select pg_temp.check((select pan from public.business_kyc where business_id = pg_temp.id('shop')) = 'ABCDE1234F', 'and its KYC details');
select pg_temp.check(pg_temp.error_code(format('select public.review_business(%L, %L)', pg_temp.id('shop'), 'needs_info')) = 'business.note_required',
  'asking for more information needs a note');
select public.review_business(pg_temp.id('shop'), 'needs_info', 'Upload the GST certificate');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b0';
select pg_temp.check((select status_note from public.businesses where id = pg_temp.id('shop')) = 'Upload the GST certificate',
  'the owner sees what Digitell needs');
select public.resubmit_business(pg_temp.id('shop'), 'Uploaded');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000dd';
select public.review_business(pg_temp.id('shop'), 'approve');
select pg_temp.check((select status = 'active' and approved_at is not null from public.businesses where id = pg_temp.id('shop')), 'the business is approved');
select pg_temp.check((select array_agg(event order by created_at) from public.business_events where business_id = pg_temp.id('shop'))
  = array['APPLIED', 'NEEDS_INFO', 'RESUBMITTED', 'APPROVE'], 'every review step is recorded');
select pg_temp.check((select count(*) from public.products) = 0, 'Digitell cannot read business catalogues');
reset role;
select pg_temp.check((select count(*) from public.notification_outbox where template = 'business_approve') = 1,
  'the owner is notified of the approval');

-- ------------------------------------------------------------ Sita accepts the staff invite
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select pg_temp.check(jsonb_array_length(public.my_context() -> 'invites') = 1, 'Sita sees her staff invite at start-up');
select public.accept_invite(pg_temp.id('staff_inv'));
select pg_temp.check((public.my_context() -> 'staff_of' -> 0 ->> 'name') = 'Omkar Hardware', 'Sita now works at the shop');
insert into public.categories (business_id, slug, name, translations)
  values (pg_temp.id('shop'), 'cement', 'Cement', '{"hi":{"name":"सीमेंट"}}');
insert into public.products (business_id, sku, name, category_id, listed_price, status, translations)
  select pg_temp.id('shop'), 'CEM-50', 'Cement bag 50kg', id, 410, 'published', '{"hi":{"name":"सीमेंट बोरी 50 किलो"}}'
  from public.categories where business_id = pg_temp.id('shop');
insert into public.products (business_id, sku, name, category_id, listed_price, status)
  select pg_temp.id('shop'), 'TMT-12', 'TMT bar 12mm', id, 72, 'published' from public.categories where business_id = pg_temp.id('shop');
select pg_temp.check(pg_temp.fails(format('select public.invite_staff(%L, %L, %L)', pg_temp.id('shop'), '9000000009', '{admin}')),
  'staff without admin cannot invite staff');
reset role;

-- ------------------------------------------------------------ inviting Priya
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
insert into pg_temp.ids values ('inv_priya', public.invite_customer(pg_temp.id('shop'), '+91 90000 00003', 'Priya ji', 'contractor', 'Met at the mandi', null, 'hi'));
select pg_temp.check(public.invite_customer(pg_temp.id('shop'), '9000000003') = pg_temp.id('inv_priya'),
  'inviting the same number again resends the same invite');
select pg_temp.check((select send_count from public.invites where id = pg_temp.id('inv_priya')) = 2, 'and counts the resend');
-- A number that already uses Digitell and one that doesn't look exactly the same to the business.
insert into pg_temp.ids values ('inv_unknown', public.invite_customer(pg_temp.id('shop'), '9888877777'));
select pg_temp.check((select count(*) from public.invites where business_id = pg_temp.id('shop') and kind = 'customer' and status = 'pending') = 2,
  'invites to a known and an unknown number look the same');
select pg_temp.check((select count(*) from public.profiles where id = '00000000-0000-0000-0000-0000000000c1') = 0,
  'the business cannot see Priya''s profile before she accepts');
select pg_temp.check(pg_temp.error_code(format('select public.invite_customer(%L, %L)', pg_temp.id('shop'), '12345')) = 'phone.invalid',
  'a wrong number is refused');
reset role;
select pg_temp.check((select locale = 'hi' and channel = 'whatsapp' and to_phone = '+919000000003' from public.notification_outbox
  where template = 'customer_invite' order by created_at limit 1), 'the invite is queued for WhatsApp in Hindi');

-- A stranger can't take Priya's invite.
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c2';
select pg_temp.check(jsonb_array_length(public.my_context() -> 'invites') = 0, 'a stranger does not see Priya''s invite');
select pg_temp.check(pg_temp.error_code(format('select public.accept_invite(%L)', pg_temp.id('inv_priya'))) = 'invite.not_found',
  'a stranger cannot accept Priya''s invite');
select pg_temp.check((select count(*) from public.invites) = 0, 'a stranger cannot list invites');
reset role;

-- An unverified phone doesn't count.
update auth.users set phone_confirmed_at = null where id = '00000000-0000-0000-0000-0000000000c1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.check(jsonb_array_length(public.my_context() -> 'invites') = 0, 'an invite needs a verified phone to show');
reset role;
update auth.users set phone_confirmed_at = now() where id = '00000000-0000-0000-0000-0000000000c1';

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.check((select count(*) from public.products) = 0, 'before accepting, Priya sees no catalogue');
select pg_temp.check((public.my_context() -> 'invites' -> 0 ->> 'business_name') = 'Omkar Hardware', 'Priya sees who invited her');
select pg_temp.check((public.accept_invite(pg_temp.id('inv_priya')) ->> 'status') = 'accepted', 'Priya accepts');
select pg_temp.check((select count(*) from public.products) = 2, 'now Priya sees the shop''s catalogue');
select pg_temp.check((public.catalog_sync(pg_temp.id('shop')) -> 'products' -> 0 ->> 'name') = 'सीमेंट बोरी 50 किलो',
  'the catalogue comes in Priya''s language');
select pg_temp.check((public.catalog_sync(pg_temp.id('shop'), null, 'en') -> 'products' -> 0 ->> 'name') = 'Cement bag 50kg',
  'or in English when asked');
reset role;

-- Changes-since sync sends only what changed. (Everything here happens at one moment, so the
-- older rows are backdated first.)
alter table public.products disable trigger products_updated_at;
update public.products set updated_at = now() - interval '1 hour' where business_id = pg_temp.id('shop');
alter table public.products enable trigger products_updated_at;
update public.products set status = 'archived' where sku = 'TMT-12' and business_id = pg_temp.id('shop');
insert into pg_temp.ids select 'tmt', id from public.products where sku = 'TMT-12' and business_id = pg_temp.id('shop');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.check(jsonb_array_length(public.catalog_sync(pg_temp.id('shop'), now() - interval '1 minute') -> 'products') = 0,
  'a sync since the last one sends no unchanged products');
select pg_temp.check(public.catalog_sync(pg_temp.id('shop'), now() - interval '1 minute') -> 'removed_product_ids'
  = jsonb_build_array(pg_temp.id('tmt')), 'and lists the product taken off sale as removed');
reset role;

-- ------------------------------------------------------------ staff now see Priya
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select pg_temp.check((select display_name = 'Priya ji' and customer_type = 'contractor' from public.business_customers
  where user_id = '00000000-0000-0000-0000-0000000000c1'), 'what the business typed becomes its record of Priya');
select pg_temp.check((select count(*) from public.profiles where id = '00000000-0000-0000-0000-0000000000c1') = 1,
  'after accepting, the business sees Priya''s profile');
select pg_temp.check(pg_temp.error_code(format('select public.invite_customer(%L, %L)', pg_temp.id('shop'), '9000000003')) = 'invite.already_customer',
  'inviting an existing customer says so');
update public.business_customers set tags = '{wholesale}', credit_days = 15 where user_id = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.check((select name from public.list_customers(pg_temp.id('shop'), 'priya')) = 'Priya ji', 'staff can search customers by name');
select pg_temp.check((select count(*) from public.list_customers(pg_temp.id('shop'), '00003')) = 1, 'and by phone digits');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.check(not (public.my_context() -> 'customer_of' -> 0 ? 'tags'), 'Priya never sees the business''s tags or notes on her');
reset role;

-- ------------------------------------------------------------ bulk import
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b0';
select pg_temp.check(public.bulk_invite_customers(pg_temp.id('shop'),
  '[{"phone":"9111111111","name":"A"},{"phone":"9000000003"},{"phone":"abc"},{"phone":"9222222222","customer_type":"government"}]')
  = '{"invited": 2, "already_customers": 1, "failed": [{"row": 3, "code": "phone.invalid", "message": "Enter a valid mobile number."}]}'::jsonb,
  'bulk import invites new numbers, skips customers and reports bad rows');
reset role;

-- ------------------------------------------------------------ QR code with approval
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
insert into pg_temp.ids select 'link', (public.create_invite_link(pg_temp.id('shop'), 'Counter QR') ->> 'id')::uuid;
select pg_temp.check(pg_temp.error_code(format('select public.create_invite_link(%L, null, false)', pg_temp.id('shop'))) = 'invite.open_link_limits',
  'a link without approval must be limited');
reset role;
create table pg_temp.code (c text);
insert into pg_temp.code select code from public.invite_links where id = pg_temp.id('link');
grant select on pg_temp.code to authenticated;
select pg_temp.check((select c ~ '^[A-Z2-9]{8}$' from pg_temp.code), 'invite codes are 8 easy-to-read characters');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c3';
select pg_temp.check((public.preview_invite_code(lower((select c from pg_temp.code))) ->> 'name') = 'Omkar Hardware',
  'scanning the code shows the business name first');
select pg_temp.check((public.join_with_code((select c from pg_temp.code), 'Ravi from Kalwari') ->> 'status') = 'requested',
  'joining by code waits for approval');
select pg_temp.check((select count(*) from public.products) = 0, 'Ravi sees nothing until approved');
select pg_temp.check(pg_temp.error_code($q$select public.join_with_code('ZZZZZZZZ')$q$) = 'invite.code_invalid', 'a wrong code is refused');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select pg_temp.check((select full_name from public.profiles where id = '00000000-0000-0000-0000-0000000000c3') = 'Ravi',
  'staff can see who is asking to join');
select public.review_join_request((select id from public.join_requests where user_id = '00000000-0000-0000-0000-0000000000c3'), true);
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c3';
select pg_temp.check((select count(*) from public.products) = 1, 'once approved, Ravi sees the catalogue');
-- Ravi leaves.
select public.leave_business(pg_temp.id('shop'));
select pg_temp.check((select count(*) from public.products) = 0, 'after leaving, the catalogue is gone');
select pg_temp.check((public.my_context() -> 'customer_of' -> 0 ->> 'link_status') = 'left', 'and the business shows as left');
reset role;

-- ------------------------------------------------------------ blocking Priya
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select public.set_customer_status(pg_temp.id('shop'), '00000000-0000-0000-0000-0000000000c1', 'blocked', 'Unpaid bills');
select pg_temp.check(pg_temp.error_code(format('select public.set_customer_status(%L, %L, %L)', pg_temp.id('shop'),
  '00000000-0000-0000-0000-0000000000c3', 'active')) = 'customer.bad_transition', 'a customer who left comes back only by invite');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.check(not public.is_business_customer(pg_temp.id('shop')), 'a blocked customer cannot buy');
select pg_temp.check((select count(*) from public.businesses) = 1, 'but still sees the business, for their history');
select pg_temp.check((public.join_with_code((select c from pg_temp.code)) ->> 'status') = 'requested',
  'a blocked customer using the QR code always needs approval');
reset role;

-- ------------------------------------------------------------ staff roles and ownership
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b0';
select pg_temp.check(pg_temp.error_code(format('select public.remove_member(%L, %L)', pg_temp.id('shop'), auth.uid())) = 'staff.owner_cannot_leave',
  'the owner cannot leave without handing over');
select public.set_member_roles(pg_temp.id('shop'), '00000000-0000-0000-0000-0000000000b1', '{finance}');
select public.transfer_ownership(pg_temp.id('shop'), '00000000-0000-0000-0000-0000000000b1');
select pg_temp.check((select owner_id from public.businesses where id = pg_temp.id('shop')) = '00000000-0000-0000-0000-0000000000b1',
  'ownership moves to Sita');
select pg_temp.check(public.has_business_role(pg_temp.id('shop'), 'admin'), 'the old owner stays on as admin');
select pg_temp.check(pg_temp.fails(format('select public.close_business(%L, %L)', pg_temp.id('shop'), 'x')),
  'only the owner can close the business');
reset role;

-- ------------------------------------------------------------ suspension
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000dd';
select public.review_business(pg_temp.id('shop'), 'suspend', 'Complaint under review');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select pg_temp.check(pg_temp.error_code(format('select public.invite_customer(%L, %L)', pg_temp.id('shop'), '9333333333')) = 'business.not_active',
  'a suspended business cannot invite customers');
select pg_temp.check((select count(*) from public.products) = 2, 'its staff can still read their catalogue');
reset role;

rollback;
