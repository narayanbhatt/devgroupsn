-- Run after the Digitell migrations on the database legacy_data.sql built.
\set ON_ERROR_STOP on
begin;
\ir ../helpers.sql

select pg_temp.check((select name = 'DEV Group' and status = 'active' and owner_id = '00000000-0000-0000-0000-0000000000a0'
  from public.businesses where id = pg_temp.dev()), 'DEV Group becomes business one, owned by its first super admin');
select pg_temp.check((select payment_details ->> 'upi_id' from public.businesses where id = pg_temp.dev()) = 'dev@upi',
  'payment details move onto the business');
select pg_temp.check(not exists (select 1 from public.app_config where key in ('payment_details', 'company_details', 'quotation_defaults')),
  'and leave the platform settings');
select pg_temp.check(exists (select 1 from public.platform_admins where user_id = '00000000-0000-0000-0000-0000000000a0'),
  'the super admin becomes a Digitell admin');
select pg_temp.check((select roles from public.business_members where user_id = '00000000-0000-0000-0000-0000000000a1')
  @> '{order_manager,finance}', 'staff keep their roles at DEV Group');
select pg_temp.check((select status = 'active' and source = 'migration' and customer_type = 'contractor' from public.business_customers
  where user_id = '00000000-0000-0000-0000-00000000000a'), 'customers become accepted DEV customers');
select pg_temp.check((select phone from public.profiles where id = '00000000-0000-0000-0000-00000000000a') = '+919876543210',
  'stored phone numbers are normalised');
select pg_temp.check(not exists (select 1 from public.products where business_id is distinct from pg_temp.dev())
  and not exists (select 1 from public.orders where business_id is distinct from pg_temp.dev())
  and not exists (select 1 from public.messages where business_id is distinct from pg_temp.dev()),
  'every existing row belongs to DEV Group');
select pg_temp.check(to_regclass('public.staff_roles') is null, 'the old staff roles table is gone');

-- Work carries on where it stopped.
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check((select count(*) from public.orders) = 1 and (select count(*) from public.messages) = 1,
  'Alice still sees her order and chat');
insert into pg_temp.ids values ('enq2', public.submit_enquiry('{"contact_person":"Alice","phone":"9876543210"}',
  (select jsonb_agg(jsonb_build_object('product_id', id, 'quantity', 1)) from public.products where sku = 'LGT-STREET-45W')));
select pg_temp.check((select enquiry_number from public.enquiries where id = pg_temp.id('enq2')) ~ '^ENQ-[0-9]{4}-0002$',
  'enquiry numbers continue from the old counter');
select pg_temp.check(public.open_conversation() is not null, 'her general chat opens without naming the business');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
insert into pg_temp.ids values ('q2', public.create_quotation(pg_temp.id('enq2')));
select public.send_quotation(pg_temp.id('q2'));
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select public.answer_quotation(pg_temp.id('q2'), 'approve');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
insert into pg_temp.ids values ('o2', public.create_order(pg_temp.id('q2')));
select pg_temp.check((select order_number from public.orders where id = pg_temp.id('o2')) ~ '^DG-[0-9]{4}-0002$',
  'orders keep the DG prefix and continue numbering');
reset role;
rollback;
