-- A small single-company DEV Group database, built with the functions as they were before
-- Digitell, so the upgrade test can check it moves in as business number one.
\set ON_ERROR_STOP on
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a0', 'root@example.com', '{"full_name":"Root"}'),
  ('00000000-0000-0000-0000-0000000000a1', 'om@example.com', '{"full_name":"Om"}'),
  ('00000000-0000-0000-0000-00000000000a', 'alice@example.com', '{"full_name":"Alice","customer_type":"contractor","phone":"98765 43210"}');
insert into public.staff_roles (user_id, role) values
  ('00000000-0000-0000-0000-0000000000a0', 'super_admin'),
  ('00000000-0000-0000-0000-0000000000a1', 'order_manager'),
  ('00000000-0000-0000-0000-0000000000a1', 'finance');
update public.app_config set value = '{"account_name": "DEV Group", "upi_id": "dev@upi"}' where key = 'payment_details';

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
create temp table legacy (k text primary key, v uuid);
insert into legacy values ('enq', public.submit_enquiry('{"contact_person":"Alice","phone":"9876543210"}',
  (select jsonb_agg(jsonb_build_object('product_id', id, 'quantity', 4)) from public.products where sku = 'SAN-DUSTBIN')));
insert into legacy values ('chat', public.open_conversation('enquiry', (select v from legacy where k = 'enq')));
select public.send_message((select v from legacy where k = 'chat'), 'When can you deliver?');
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
insert into legacy values ('q', public.create_quotation((select v from legacy where k = 'enq')));
select public.send_quotation((select v from legacy where k = 'q'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select public.answer_quotation((select v from legacy where k = 'q'), 'approve');
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
select public.create_order((select v from legacy where k = 'q'));
reset role;
reset request.jwt.claim.sub;
