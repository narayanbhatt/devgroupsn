-- Isolation between businesses: two businesses that share a customer and a member of staff
-- must never see or touch each other's rows. Also businesses buying from businesses.
-- Rolled back at the end.
\set ON_ERROR_STOP on
begin;

-- DEV Group (seed) and Kisan Traders (k).
-- x = Asha, customer of both          y = Yash, order manager at DEV and catalogue admin at Kisan
-- m = Meena, DEV order manager only   f = DEV finance
-- k = Kamal, owner of Kisan           w = Wasim, Kisan support agent    z = Zoya, Kisan purchaser
insert into auth.users (id, email, phone, phone_confirmed_at, email_confirmed_at, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e1', 'asha@example.com', '919100000001', now(), now(), '{"full_name":"Asha"}'),
  ('00000000-0000-0000-0000-0000000000e2', 'yash@example.com', '919100000002', now(), now(), '{"full_name":"Yash"}'),
  ('00000000-0000-0000-0000-0000000000e3', 'meena@example.com', '919100000003', now(), now(), '{"full_name":"Meena"}'),
  ('00000000-0000-0000-0000-0000000000e4', 'fin@example.com', '919100000004', now(), now(), '{"full_name":"Fin"}'),
  ('00000000-0000-0000-0000-0000000000e5', 'kamal@example.com', '919100000005', now(), now(), '{"full_name":"Kamal"}'),
  ('00000000-0000-0000-0000-0000000000e6', 'wasim@example.com', '919100000006', now(), now(), '{"full_name":"Wasim"}'),
  ('00000000-0000-0000-0000-0000000000e7', 'zoya@example.com', '919100000007', now(), now(), '{"full_name":"Zoya"}'),
  ('00000000-0000-0000-0000-0000000000dd', 'root@example.com', null, null, now(), '{}');
\ir helpers.sql
insert into public.platform_admins (user_id) values ('00000000-0000-0000-0000-0000000000dd');

insert into public.businesses (id, name, status, owner_id, number_prefixes, approved_at) values
  ('b0000000-0000-4000-8000-00000000000b', 'Kisan Traders', 'active', '00000000-0000-0000-0000-0000000000e5',
   '{"enquiry":"KT-ENQ","quotation":"KT-Q","order":"KT"}', now());
create function pg_temp.kisan() returns uuid language sql immutable as $$ select 'b0000000-0000-4000-8000-00000000000b'::uuid $$;
grant execute on function pg_temp.kisan() to authenticated;
select pg_temp.make_staff(pg_temp.kisan(), '00000000-0000-0000-0000-0000000000e5', '{admin}'),
       pg_temp.make_staff(pg_temp.kisan(), '00000000-0000-0000-0000-0000000000e2', '{catalog_admin}'),
       pg_temp.make_staff(pg_temp.kisan(), '00000000-0000-0000-0000-0000000000e6', '{support_agent}'),
       pg_temp.make_staff(pg_temp.kisan(), '00000000-0000-0000-0000-0000000000e7', '{purchaser}'),
       pg_temp.make_staff(pg_temp.dev(), '00000000-0000-0000-0000-0000000000e2', '{order_manager}'),
       pg_temp.make_staff(pg_temp.dev(), '00000000-0000-0000-0000-0000000000e3', '{order_manager}'),
       pg_temp.make_staff(pg_temp.dev(), '00000000-0000-0000-0000-0000000000e4', '{finance}'),
       pg_temp.make_customer(pg_temp.dev(), '00000000-0000-0000-0000-0000000000e1'),
       pg_temp.make_customer(pg_temp.kisan(), '00000000-0000-0000-0000-0000000000e1');
insert into public.categories (business_id, slug, name) values (pg_temp.kisan(), 'seeds', 'Seeds');
insert into public.products (business_id, sku, name, category_id, listed_price, status)
  select pg_temp.kisan(), 'FUR-RCC-BENCH', 'Wheat seed 40kg', id, 1800, 'published' from public.categories where business_id = pg_temp.kisan();
insert into pg_temp.ids
  select 'dev_bench', id from public.products where sku = 'FUR-RCC-BENCH' and business_id = pg_temp.dev()
  union all select 'kisan_seed', id from public.products where sku = 'FUR-RCC-BENCH' and business_id = pg_temp.kisan();
select pg_temp.check(pg_temp.id('dev_bench') <> pg_temp.id('kisan_seed'), 'two businesses can use the same SKU');

-- Every table that carries business_id, for the leak checks below.
create table pg_temp.tenant_tables as
  select c.table_name::text as t from information_schema.columns c
  join information_schema.tables x on x.table_schema = c.table_schema and x.table_name = c.table_name and x.table_type = 'BASE TABLE'
  where c.table_schema = 'public' and c.column_name = 'business_id';
grant select on pg_temp.tenant_tables to authenticated;
-- Rows of business b the caller can read, across every tenant table and the link tables.
create function pg_temp.visible_rows_of(b uuid) returns int language plpgsql as $$
declare
  n int := 0;
  k int;
  r record;
begin
  for r in select t from pg_temp.tenant_tables loop
    -- A table the app can't read at all (counters, outbox) can't leak either.
    continue when not has_table_privilege(current_user, 'public.' || r.t, 'select');
    execute format('select count(*) from public.%I where business_id = $1', r.t) into k using b;
    n := n + k;
  end loop;
  return n;
end $$;
grant execute on function pg_temp.visible_rows_of(uuid) to authenticated;
select pg_temp.check((select count(*) from pg_temp.tenant_tables) >= 20, 'the leak check covers every business-owned table');

-- ------------------------------------------------------------ Asha buys from both
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e1';
select pg_temp.check((select count(*) from public.products where business_id = pg_temp.kisan()) = 1
  and (select count(*) from public.products where business_id = pg_temp.dev()) = 10, 'Asha sees both catalogues');
select pg_temp.check(pg_temp.error_code(format($q$select public.submit_enquiry('{"contact_person":"Asha","phone":"9100000001"}',
  '[{"product_id":"%s","quantity":1},{"product_id":"%s","quantity":1}]')$q$, pg_temp.id('dev_bench'), pg_temp.id('kisan_seed')))
  = 'enquiry.product_unavailable', 'one enquiry cannot mix two businesses'' products');
insert into pg_temp.ids values ('dev_enq', public.submit_enquiry('{"contact_person":"Asha","phone":"9100000001"}',
  jsonb_build_array(jsonb_build_object('product_id', pg_temp.id('dev_bench'), 'quantity', 5))));
insert into pg_temp.ids values ('kisan_enq', public.submit_enquiry('{"contact_person":"Asha","phone":"9100000001"}',
  jsonb_build_array(jsonb_build_object('product_id', pg_temp.id('kisan_seed'), 'quantity', 2))));
select pg_temp.check((select enquiry_number from public.enquiries where id = pg_temp.id('kisan_enq')) ~ '^KT-ENQ-[0-9]{4}-0001$'
  and (select enquiry_number from public.enquiries where id = pg_temp.id('dev_enq')) ~ '^ENQ-[0-9]{4}-0001$',
  'each business numbers its enquiries with its own prefix');
insert into pg_temp.ids values ('dev_chat', public.open_conversation('general', null, null, pg_temp.dev()));
insert into pg_temp.ids values ('kisan_chat', public.open_conversation('general', null, null, pg_temp.kisan()));
select pg_temp.check(pg_temp.error_code('select public.open_conversation()') = 'chat.business_required',
  'with two businesses, a general chat must say which one');
select public.send_message(pg_temp.id('dev_chat'), 'Benches for the school?');
select public.send_message(pg_temp.id('kisan_chat'), 'Is the seed certified?');
select pg_temp.check((select count(distinct business_name) from public.list_conversations()) = 2,
  'Asha''s chat list shows both businesses, each named');
select pg_temp.check(jsonb_array_length(public.my_context() -> 'customer_of') = 2, 'my_context lists both businesses');
reset role;

-- ------------------------------------------------------------ DEV-only staff see nothing of Kisan
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e3';
select pg_temp.check(pg_temp.visible_rows_of(pg_temp.kisan()) = 0, 'DEV staff can read no Kisan row in any table');
select pg_temp.check((select count(*) from public.businesses where id = pg_temp.kisan()) = 0, 'DEV staff cannot see that Kisan exists');
select pg_temp.check((select count(*) from public.business_customers where business_id = pg_temp.kisan()) = 0,
  'DEV staff cannot tell Asha also buys from Kisan');
select pg_temp.check((select count(*) from public.business_members where business_id = pg_temp.kisan()) = 0,
  'DEV staff cannot see Kisan''s staff');
select pg_temp.check((select count(*) from public.list_conversations()) = 1, 'DEV staff see only DEV chats');
select pg_temp.check(pg_temp.fails(format('select public.create_quotation(%L)', pg_temp.id('kisan_enq'))),
  'DEV staff cannot quote on a Kisan enquiry');
select pg_temp.check(pg_temp.fails(format('select public.send_message(%L, %L)', pg_temp.id('kisan_chat'), 'hi')),
  'DEV staff cannot write in a Kisan chat');
select pg_temp.check(pg_temp.fails(format('select public.open_conversation(%L, null, %L, %L)', 'general',
  '00000000-0000-0000-0000-0000000000e1', pg_temp.kisan())), 'DEV staff cannot open a chat for Kisan');
insert into pg_temp.ids values ('dev_q', public.create_quotation(pg_temp.id('dev_enq')));
select pg_temp.check(pg_temp.fails(format($q$insert into public.quotation_items (quotation_id, product_id, description, quantity, unit_price)
  values (%L, %L, 'x', 1, 1)$q$, pg_temp.id('dev_q'), pg_temp.id('kisan_seed'))), 'a DEV quotation cannot point at a Kisan product');
select pg_temp.check(pg_temp.error_code(format($q$insert into public.quotation_items (business_id, quotation_id, description, quantity, unit_price)
  values (%L, %L, 'x', 1, 1)$q$, pg_temp.kisan(), pg_temp.id('dev_q'))) is null
  and (select count(*) from public.quotation_items where quotation_id = pg_temp.id('dev_q') and business_id = pg_temp.kisan()) = 0,
  'a line claiming another business is filed under its quotation''s business');
select pg_temp.check(pg_temp.fails(format($q$insert into public.products (business_id, sku, name, category_id) values (%L, 'X', 'X',
  (select id from public.categories limit 1))$q$, pg_temp.kisan())), 'DEV staff cannot add products to Kisan');
reset role;

-- ------------------------------------------------------------ Kisan staff see nothing of DEV
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e6';
select pg_temp.check(pg_temp.visible_rows_of(pg_temp.dev()) = 0, 'Kisan staff can read no DEV row in any table');
select pg_temp.check((select count(*) from public.enquiries) = 1, 'Kisan staff see only Kisan''s enquiry from Asha');
select pg_temp.check((select count(*) from public.profiles where id = '00000000-0000-0000-0000-0000000000e3') = 0,
  'Kisan staff cannot see DEV''s staff');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e5';
select pg_temp.check(pg_temp.visible_rows_of(pg_temp.dev()) = 0, 'Kisan''s owner can read no DEV row either');
reset role;

-- ------------------------------------------------------------ Yash works at both, with different roles
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e2';
select pg_temp.check((select count(*) from public.enquiries) = 2, 'Yash sees the enquiries of both businesses he works at');
select pg_temp.check(pg_temp.fails(format('select public.create_quotation(%L)', pg_temp.id('kisan_enq'))),
  'but cannot quote at Kisan, where he is only catalogue admin');
select pg_temp.check(pg_temp.fails($q$update public.products set listed_price = 1 where business_id = 'd0000000-0000-4000-8000-000000000001'$q$)
  or (select count(*) from public.products where business_id = pg_temp.dev() and listed_price = 1) = 0,
  'and cannot change DEV prices, where he is only order manager');
update public.products set listed_price = 1900 where id = pg_temp.id('kisan_seed');
select pg_temp.check((select listed_price from public.products where id = pg_temp.id('kisan_seed')) = 1900, 'he can change Kisan prices');
select pg_temp.check(jsonb_array_length(public.my_context() -> 'staff_of') = 2, 'my_context lists both workplaces');
reset role;

-- ------------------------------------------------------------ a business buying from a business
-- DEV invites Kamal's number; he accepts for Kisan Traders.
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e3';
insert into pg_temp.ids values ('inv_kisan', public.invite_customer(pg_temp.dev(), '9100000005', 'Kisan Traders'));
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e6';
select pg_temp.check(pg_temp.error_code(format('select public.accept_invite(%L, %L)', pg_temp.id('inv_kisan'), pg_temp.kisan())) = 'invite.not_found',
  'only the invited person can accept, even for their business');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e5';
select pg_temp.check(pg_temp.error_code(format('select public.accept_invite(%L, %L)', pg_temp.id('inv_kisan'), pg_temp.dev())) = 'buyer.same_business'
  or pg_temp.error_code(format('select public.accept_invite(%L, %L)', pg_temp.id('inv_kisan'), pg_temp.dev())) = 'buyer.not_admin',
  'an invite can''t be accepted for a business the person doesn''t run');
select public.accept_invite(pg_temp.id('inv_kisan'), pg_temp.kisan());
select pg_temp.check((public.my_context() -> 'buying_for' -> 0 ->> 'as_business_name') = 'Kisan Traders', 'Kamal now buys from DEV for Kisan');
select pg_temp.check(jsonb_array_length(public.my_context() -> 'customer_of') = 0, 'not as a customer in person');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e7';
select pg_temp.check((select count(*) from public.products where business_id = pg_temp.dev()) = 10, 'Kisan''s purchaser Zoya sees DEV''s catalogue');
select pg_temp.check(pg_temp.error_code(format($q$select public.submit_enquiry('{"contact_person":"Zoya","phone":"9100000007"}',
  '[{"product_id":"%s","quantity":3}]')$q$, pg_temp.id('dev_bench'))) = 'enquiry.not_customer',
  'Zoya buys only for Kisan, not in person');
insert into pg_temp.ids values ('b2b_enq', public.submit_enquiry(
  jsonb_build_object('contact_person', 'Zoya', 'phone', '9100000007', 'buyer_business_id', pg_temp.kisan()),
  jsonb_build_array(jsonb_build_object('product_id', pg_temp.id('dev_bench'), 'quantity', 30))));
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e6';
select pg_temp.check((select count(*) from public.products where business_id = pg_temp.dev()) = 0,
  'Kisan staff without the purchaser role don''t see DEV''s catalogue');
select pg_temp.check((select count(*) from public.enquiries where id = pg_temp.id('b2b_enq')) = 0, 'or Kisan''s purchases');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e3';
select pg_temp.check((select buyer_business_id from public.enquiries where id = pg_temp.id('b2b_enq')) = pg_temp.kisan(),
  'DEV sees the enquiry comes from Kisan Traders');
select pg_temp.check((select name from public.businesses where id = pg_temp.kisan()) = 'Kisan Traders', 'and can see its buyer''s name');
select pg_temp.check((select count(*) from public.business_customers where business_id = pg_temp.kisan()) = 0,
  'but still nothing inside Kisan');
insert into pg_temp.ids values ('b2b_q', public.create_quotation(pg_temp.id('b2b_enq')));
select public.send_quotation(pg_temp.id('b2b_q'));
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e5';
select pg_temp.check((select count(*) from public.quotations where id = pg_temp.id('b2b_q')) = 1, 'Kisan''s owner sees the quotation to Kisan');
select pg_temp.check(public.answer_quotation(pg_temp.id('b2b_q'), 'approve') = 'approved', 'and approves it for Kisan');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e3';
insert into pg_temp.ids values ('b2b_o', public.create_order(pg_temp.id('b2b_q')));
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e7';
select pg_temp.check((select buyer_business_id from public.orders where id = pg_temp.id('b2b_o')) = pg_temp.kisan(), 'Zoya sees Kisan''s order');
select pg_temp.check(public.submit_payment(pg_temp.id('b2b_o'), 1000, 'upi', 'UPI123', current_date) is not null,
  'and records a payment for it');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e1';
select pg_temp.check((select count(*) from public.enquiries where id = pg_temp.id('b2b_enq')) = 0, 'Asha cannot see Kisan''s purchases');
reset role;
-- Kisan stops buying from DEV: history stays, buying stops.
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e5';
select public.leave_business(pg_temp.dev(), pg_temp.kisan());
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e7';
select pg_temp.check((select count(*) from public.orders where id = pg_temp.id('b2b_o')) = 1, 'after leaving, Kisan keeps its order history');
select pg_temp.check((select count(*) from public.products where business_id = pg_temp.dev()) = 0, 'but loses DEV''s catalogue');
reset role;

-- ------------------------------------------------------------ a customer adds their own business
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e1';
insert into pg_temp.ids values ('asha_biz', public.apply_for_business('{"name":"Asha Builders","bring_suppliers":true}'));
select pg_temp.check((select count(*) from public.business_buyers where buyer_id = pg_temp.id('asha_biz')) = 2,
  'registering a business with bring_suppliers connects it to both suppliers Asha uses');
select pg_temp.check(pg_temp.error_code(format($q$select public.submit_enquiry(jsonb_build_object('contact_person','Asha','phone','9100000001',
  'buyer_business_id', %L::uuid), '[{"product_id":"%s","quantity":1}]')$q$, pg_temp.id('asha_biz'), pg_temp.id('dev_bench'))) = 'enquiry.not_purchaser',
  'it can''t buy until Digitell approves it');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000dd';
select public.review_business(pg_temp.id('asha_biz'), 'approve');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e1';
insert into pg_temp.ids values ('asha_b2b', public.submit_enquiry(jsonb_build_object('contact_person', 'Asha', 'phone', '9100000001',
  'buyer_business_id', pg_temp.id('asha_biz')), jsonb_build_array(jsonb_build_object('product_id', pg_temp.id('dev_bench'), 'quantity', 1))));
select pg_temp.check((select count(*) from public.enquiries where customer_id = auth.uid()) = 3,
  'once approved, Asha buys for her business and keeps her personal enquiries');
select pg_temp.check(jsonb_array_length(public.my_context() -> 'customer_of') = 2 and jsonb_array_length(public.my_context() -> 'buying_for') = 2,
  'she still buys in person, and now also for Asha Builders');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e3';
select pg_temp.check((select count(*) from public.business_buyers where buyer_id = pg_temp.id('asha_biz')) = 1,
  'DEV sees only its own link to Asha Builders');
select public.set_buyer_status(pg_temp.dev(), pg_temp.id('asha_biz'), 'blocked', 'Paused');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e1';
select pg_temp.check(pg_temp.error_code(format('select public.buy_as_business(%L, %L)', pg_temp.dev(), pg_temp.id('asha_biz'))) = 'buyer.blocked',
  'a blocked business cannot reconnect itself');
select pg_temp.check(public.is_person_customer(pg_temp.dev()), 'blocking Asha Builders leaves Asha''s own link alone');
reset role;

rollback;
