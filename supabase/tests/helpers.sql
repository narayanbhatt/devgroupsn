-- Shared helpers for the database tests. Included at the top of each test with \ir,
-- inside the test's transaction, so everything here is rolled back with it.
create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin
  if not coalesce(ok, false) then raise exception 'FAILED: %', what; end if;
  raise notice 'ok - %', what;
end $$;
grant execute on function pg_temp.check(boolean, text) to anon, authenticated;

create table pg_temp.ids (k text primary key, v uuid);
grant all on pg_temp.ids to authenticated;
create function pg_temp.id(key text) returns uuid language sql as $$ select v from pg_temp.ids where k = key $$;
grant execute on function pg_temp.id(text) to authenticated;

-- True when the statement raises an error.
create function pg_temp.fails(sql text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  return true;
end $$;
grant execute on function pg_temp.fails(text) to authenticated, anon;

-- The error's hint code (the app's translation key), or null when it doesn't fail.
create function pg_temp.error_code(sql text) returns text language plpgsql as $$
declare
  h text;
begin
  execute sql;
  return null;
exception when others then
  get stacked diagnostics h = pg_exception_hint;
  return coalesce(nullif(h, ''), 'no-code');
end $$;
grant execute on function pg_temp.error_code(text) to authenticated, anon;

-- DEV Group, the business seed.sql creates.
create function pg_temp.dev() returns uuid language sql immutable as $$ select 'd0000000-0000-4000-8000-000000000001'::uuid $$;
grant execute on function pg_temp.dev() to authenticated, anon;

-- Test shortcuts that skip the invite flow (run as the database owner, before set role).
create function pg_temp.make_customer(b uuid, u uuid) returns void language sql as $$
  insert into public.business_customers (business_id, user_id, source) values (b, u, 'invite')
  on conflict (business_id, user_id) do update set status = 'active';
$$;
create function pg_temp.make_staff(b uuid, u uuid, r public.business_role[]) returns void language sql as $$
  insert into public.business_members (business_id, user_id, roles) values (b, u, r)
  on conflict (business_id, user_id) do update set roles = excluded.roles, is_active = true;
$$;
