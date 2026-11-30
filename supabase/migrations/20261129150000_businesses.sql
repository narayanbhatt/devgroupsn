-- Digitell, part 1: many businesses on one database.
--
-- How it works
-- * A person exists once (profiles). Three separate links tie a person to a business:
--   business_members (staff, with roles), business_customers (a customer link, created only
--   by a business: see the onboarding migration) and platform_admins (Digitell's own team).
-- * A business can also be a customer of another business (business_buyers). Its staff with
--   the purchaser role (and its owner and admins) then browse, enquire, approve and pay on the
--   buying business's behalf, and see each other's purchases from that seller.
-- * Everything a business owns carries business_id. Child rows copy it from their parent in
--   the database (never from the app), and composite foreign keys such as
--   (business_id, product_id) stop a row in one business pointing at another business's row.
-- * Row-level security reads the link tables through a few security-definer helpers:
--   is_business_staff(), has_business_role(), is_business_customer(), is_platform_admin().
--   These replace the single-company is_staff() and has_role().
-- * An existing DEV Group database is moved in place: when this runs on a database that
--   already has people or products, they become business number one ("DEV Group"),
--   with staff roles, customers, numbering and settings carried over.
--
-- Errors raised by new code carry a short code in the HINT field (for example
-- 'enquiry.not_customer') so the app can show its own English or Hindi text.

-- ---------------------------------------------------------------------------
-- Types and small helpers
-- ---------------------------------------------------------------------------
create type public.business_status as enum ('applied', 'needs_info', 'rejected', 'active', 'suspended', 'closed');
create type public.business_role as enum (
  'admin', 'catalog_admin', 'order_manager', 'project_manager', 'finance', 'support_agent', 'purchaser'
);
create type public.customer_link_status as enum ('active', 'left', 'blocked');

-- Raises an error with a stable code the app can translate.
-- state: '42501' (not allowed) or '22023' (bad input) or 'P0001' (other).
create or replace function public.fail(code text, msg text, state text default 'P0001')
returns void language plpgsql set search_path = '' as $$
begin
  raise exception using message = msg, errcode = state, hint = code;
end $$;

-- Indian mobile numbers in any common shape become +91XXXXXXXXXX. Other international
-- numbers need a leading + (or come from Supabase Auth, which stores them without it).
-- Returns null when the number can't be right.
create or replace function public.normalize_phone(p text)
returns text language plpgsql immutable set search_path = '' as $$
declare
  d text;
begin
  if p is null or trim(p) = '' then return null; end if;
  d := regexp_replace(p, '[^0-9]', '', 'g');
  if left(trim(p), 1) = '+' then
    return case when length(d) between 8 and 15 then '+' || d end;
  end if;
  if length(d) = 11 and left(d, 1) = '0' then d := substr(d, 2); end if;
  if length(d) = 10 and left(d, 1) between '6' and '9' then return '+91' || d; end if;
  if length(d) between 11 and 15 and left(d, 1) <> '0' then return '+' || d; end if;
  return null;
end $$;

-- ---------------------------------------------------------------------------
-- Profiles: language, and phone taken from phone sign-in
-- ---------------------------------------------------------------------------
alter table public.profiles add column locale text not null default 'en' check (locale in ('en', 'hi'));
update public.profiles set phone = coalesce(public.normalize_phone(phone), phone) where phone is not null;
create index profiles_phone_idx on public.profiles (phone);
grant update (locale) on public.profiles to authenticated;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  ctype public.customer_type := 'individual';
  ph text := coalesce(public.normalize_phone(new.phone), public.normalize_phone(meta ->> 'phone'));
begin
  if meta ->> 'customer_type' in ('individual', 'business', 'government', 'institution', 'contractor') then
    ctype := (meta ->> 'customer_type')::public.customer_type;
  end if;
  insert into public.profiles (id, email, full_name, phone, customer_type, locale)
  values (
    new.id,
    new.email,
    left(coalesce(meta ->> 'full_name', meta ->> 'name'), 200),
    ph,
    ctype,
    case when meta ->> 'locale' in ('en', 'hi') then meta ->> 'locale' else 'en' end
  );
  return new;
end $$;

-- Keep the profile's phone and email in step with what the person verified.
create or replace function public.sync_profile_identity()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.profiles
     set email = new.email,
         phone = coalesce(public.normalize_phone(new.phone), phone)
   where id = new.id;
  return new;
end $$;
create trigger on_auth_user_identity_changed after update of email, phone on auth.users
  for each row when (old.email is distinct from new.email or old.phone is distinct from new.phone)
  execute function public.sync_profile_identity();
revoke execute on function public.sync_profile_identity() from public, anon, authenticated;

-- The caller's verified phone and email, used to match invites.
create or replace function public.my_verified_phone()
returns text language sql stable security definer set search_path = '' as $$
  select public.normalize_phone(u.phone) from auth.users u
  where u.id = auth.uid() and u.phone_confirmed_at is not null;
$$;
create or replace function public.my_verified_email()
returns text language sql stable security definer set search_path = '' as $$
  select lower(u.email) from auth.users u
  where u.id = auth.uid() and u.email_confirmed_at is not null and u.email is not null;
$$;

-- ---------------------------------------------------------------------------
-- Platform admins (Digitell's own team). Granted with SQL only, never from the app.
-- ---------------------------------------------------------------------------
create table public.platform_admins (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  granted_at timestamptz not null default now()
);

create or replace function public.is_platform_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.platform_admins a join public.profiles p on p.id = a.user_id
    where a.user_id = auth.uid() and p.status = 'active'
  );
$$;

-- ---------------------------------------------------------------------------
-- Businesses
-- ---------------------------------------------------------------------------
create table public.businesses (
  id uuid primary key default gen_random_uuid(),
  -- What customers see.
  name text not null check (length(trim(name)) between 2 and 120),
  legal_name text check (legal_name is null or length(trim(legal_name)) between 2 and 200),
  category text check (category is null or length(category) <= 80),
  description text check (description is null or length(description) <= 2000),
  phone text,
  email text,
  address_line1 text,
  address_line2 text,
  city text,
  state text,
  pincode text check (pincode is null or pincode ~ '^[1-9][0-9]{5}$'),
  gstin text check (gstin is null or gstin ~ '^[0-9]{2}[A-Z0-9]{13}$'),
  logo_path text,
  brand_color text check (brand_color is null or brand_color ~ '^#[0-9A-Fa-f]{6}$'),
  default_locale text not null default 'en' check (default_locale in ('en', 'hi')),
  -- Lifecycle, set only by the review and ownership functions.
  status public.business_status not null default 'applied',
  status_note text,
  -- Null only for a business imported before anyone claimed it.
  owner_id uuid references public.profiles (id),
  -- Settings the business controls.
  number_prefixes jsonb not null default '{"enquiry": "ENQ", "quotation": "Q", "order": "ORD"}'
    check (jsonb_typeof(number_prefixes) = 'object'),
  quotation_defaults jsonb not null default
    '{"validity_days": 30, "gst_rate": 18, "terms": "Prices are valid until the date shown. Taxes as applicable."}'
    check (jsonb_typeof(quotation_defaults) = 'object'),
  payment_details jsonb not null default '{}' check (jsonb_typeof(payment_details) = 'object'),
  -- Digitell plan and limits (null = no limit). Recorded from day one even while free.
  plan text not null default 'pilot',
  max_staff int check (max_staff is null or max_staff > 0),
  max_customers int check (max_customers is null or max_customers > 0),
  applied_at timestamptz not null default now(),
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index businesses_owner_idx on public.businesses (owner_id);
create index businesses_status_idx on public.businesses (status);
create trigger businesses_updated_at before update on public.businesses
  for each row execute function public.set_updated_at();

-- Know-your-business details. Seen only by the business's owner and admins, and Digitell.
create table public.business_kyc (
  business_id uuid primary key references public.businesses (id) on delete cascade,
  pan text check (pan is null or pan ~ '^[A-Z]{5}[0-9]{4}[A-Z]$'),
  registration_type text check (registration_type is null or registration_type in
    ('proprietorship', 'partnership', 'llp', 'private_limited', 'public_limited', 'trust', 'society', 'other')),
  note_for_reviewer text check (note_for_reviewer is null or length(note_for_reviewer) <= 2000),
  updated_at timestamptz not null default now()
);
create trigger business_kyc_updated_at before update on public.business_kyc
  for each row execute function public.set_updated_at();

-- What happened to a business: applied, approved, suspended, ownership moved...
create table public.business_events (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  event text not null,
  actor_id uuid default auth.uid() references public.profiles (id),
  note text,
  created_at timestamptz not null default now()
);
create index business_events_business_idx on public.business_events (business_id, created_at);

-- Staff: one row per person per business. The owner always has a row too.
create table public.business_members (
  business_id uuid not null references public.businesses (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  roles public.business_role[] not null default '{}',
  title text check (title is null or length(title) <= 80),
  is_active boolean not null default true,
  added_by uuid references public.profiles (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (business_id, user_id)
);
create index business_members_user_idx on public.business_members (user_id);
create trigger business_members_updated_at before update on public.business_members
  for each row execute function public.set_updated_at();

-- Customer links. Only the onboarding functions create them.
create table public.business_customers (
  business_id uuid not null references public.businesses (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  status public.customer_link_status not null default 'active',
  -- The business's own view of the customer. The customer never sees these.
  customer_type public.customer_type not null default 'individual',
  display_name text check (display_name is null or length(display_name) <= 200),
  tags text[] not null default '{}',
  notes text check (notes is null or length(notes) <= 4000),
  internal_ref text check (internal_ref is null or length(internal_ref) <= 80),
  credit_days int check (credit_days is null or credit_days between 0 and 365),
  source text not null check (source in ('invite', 'link', 'import', 'migration')),
  added_by uuid references public.profiles (id),
  joined_at timestamptz not null default now(),
  status_changed_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (business_id, user_id)
);
create index business_customers_user_idx on public.business_customers (user_id);
create index business_customers_status_idx on public.business_customers (business_id, status);
create trigger business_customers_updated_at before update on public.business_customers
  for each row execute function public.set_updated_at();

-- A business buying from another business. Created only by the onboarding functions, like
-- customer links. The seller's private fields work the same way as on business_customers.
create table public.business_buyers (
  seller_id uuid not null references public.businesses (id) on delete cascade,
  buyer_id uuid not null references public.businesses (id) on delete cascade,
  status public.customer_link_status not null default 'active',
  customer_type public.customer_type not null default 'business',
  display_name text check (display_name is null or length(display_name) <= 200),
  tags text[] not null default '{}',
  notes text check (notes is null or length(notes) <= 4000),
  internal_ref text check (internal_ref is null or length(internal_ref) <= 80),
  credit_days int check (credit_days is null or credit_days between 0 and 365),
  source text not null check (source in ('invite', 'link', 'import')),
  added_by uuid references public.profiles (id),
  -- Who accepted for the buying business.
  accepted_by uuid references public.profiles (id),
  joined_at timestamptz not null default now(),
  status_changed_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (seller_id, buyer_id),
  check (seller_id <> buyer_id)
);
create index business_buyers_buyer_idx on public.business_buyers (buyer_id);
create trigger business_buyers_updated_at before update on public.business_buyers
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Access helpers. Security definer so policies can call them without recursion.
-- ---------------------------------------------------------------------------
-- Active staff of the business, whatever its status (a closed business can still be read).
create or replace function public.is_business_staff(b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.business_members m join public.profiles p on p.id = m.user_id
    where m.business_id = b and m.user_id = auth.uid() and m.is_active and p.status = 'active'
  );
$$;

-- May the caller act in this role? Owners and admins may do everything. Nobody acts for a
-- rejected or closed business.
create or replace function public.has_business_role(b uuid, r public.business_role)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.business_members m
    join public.profiles p on p.id = m.user_id
    join public.businesses x on x.id = m.business_id
    where m.business_id = b and m.user_id = auth.uid() and m.is_active and p.status = 'active'
      and x.status not in ('rejected', 'closed')
      and (x.owner_id = m.user_id or 'admin' = any (m.roles) or r = any (m.roles))
  );
$$;

-- Owner or admin, for reading the business's private details (any status).
create or replace function public.is_business_admin(b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.business_members m
    join public.profiles p on p.id = m.user_id
    join public.businesses x on x.id = m.business_id
    where m.business_id = b and m.user_id = auth.uid() and m.is_active and p.status = 'active'
      and (x.owner_id = m.user_id or 'admin' = any (m.roles))
  );
$$;

create or replace function public.is_business_owner(b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.businesses x join public.profiles p on p.id = x.owner_id
    where x.id = b and x.owner_id = auth.uid() and p.status = 'active'
  );
$$;

-- An active customer of a live business, in person.
create or replace function public.is_person_customer(b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.business_customers c
    join public.businesses x on x.id = c.business_id
    join public.profiles p on p.id = c.user_id
    where c.business_id = b and c.user_id = auth.uid()
      and c.status = 'active' and x.status = 'active' and p.status = 'active'
  );
$$;

-- May the caller buy from seller s on behalf of business buyer? Both businesses are live,
-- the link is active, and the caller is a purchaser (or owner or admin) of the buyer.
create or replace function public.buys_for(s uuid, buyer uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.business_buyers bb
    join public.businesses x on x.id = bb.seller_id
    join public.businesses y on y.id = bb.buyer_id
    where bb.seller_id = s and bb.buyer_id = buyer and bb.status = 'active'
      and x.status = 'active' and y.status = 'active'
      and public.has_business_role(buyer, 'purchaser')
  );
$$;

-- An active customer of a live business, in person or buying for one of their businesses:
-- may browse, enquire, pay and chat.
create or replace function public.is_business_customer(b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_person_customer(b)
    or exists (select 1 from public.business_buyers bb where bb.seller_id = b and public.buys_for(b, bb.buyer_id));
$$;

-- Any customer link, including one the customer left or was blocked from (history stays readable).
create or replace function public.is_linked_customer(b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.business_customers c where c.business_id = b and c.user_id = auth.uid())
    or exists (select 1 from public.business_buyers bb
               where bb.seller_id = b and public.is_business_staff(bb.buyer_id)
                 and exists (select 1 from public.business_members m where m.business_id = bb.buyer_id
                             and m.user_id = auth.uid() and m.is_active
                             and ('purchaser' = any (m.roles) or 'admin' = any (m.roles)
                                  or m.user_id = (select owner_id from public.businesses where id = bb.buyer_id))));
$$;

-- May the caller see records bought on behalf of this business? (Any link status: history.)
create or replace function public.is_purchaser_of(buyer uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.business_members m
    join public.profiles p on p.id = m.user_id
    join public.businesses x on x.id = m.business_id
    where m.business_id = buyer and m.user_id = auth.uid() and m.is_active and p.status = 'active'
      and (x.owner_id = m.user_id or 'admin' = any (m.roles) or 'purchaser' = any (m.roles))
  );
$$;

-- ---------------------------------------------------------------------------
-- Move an existing DEV Group database in as business number one.
-- Does nothing on a new, empty database.
-- ---------------------------------------------------------------------------
do $$
declare
  dev constant uuid := 'd0000000-0000-4000-8000-000000000001';
  own uuid;
  company jsonb;
  pay jsonb;
  qd jsonb;
begin
  if not exists (select 1 from public.profiles) and not exists (select 1 from public.products) then
    return;
  end if;
  select user_id into own from public.staff_roles where role = 'super_admin' order by granted_at limit 1;
  if own is null then select user_id into own from public.staff_roles order by granted_at limit 1; end if;
  select value into company from public.app_config where key = 'company_details';
  select value into pay from public.app_config where key = 'payment_details';
  select value into qd from public.app_config where key = 'quotation_defaults';

  insert into public.businesses (id, name, phone, email, address_line1, gstin, status, owner_id,
    number_prefixes, quotation_defaults, payment_details, plan, approved_at)
  values (dev, coalesce(nullif(company ->> 'name', ''), 'DEV Group'),
    nullif(company ->> 'phone', ''), nullif(company ->> 'email', ''), nullif(company ->> 'address', ''),
    case when company ->> 'gstin' ~ '^[0-9]{2}[A-Z0-9]{13}$' then company ->> 'gstin' end,
    'active', own,
    '{"enquiry": "ENQ", "quotation": "Q", "order": "DG"}',
    coalesce(qd, '{"validity_days": 30, "gst_rate": 18, "terms": "Prices are valid until the date shown. Taxes as applicable."}'),
    coalesce(pay, '{}'), 'founding', now());
  insert into public.business_kyc (business_id) values (dev);
  insert into public.business_events (business_id, event, actor_id, note)
  values (dev, 'IMPORTED', null, 'Moved in from the single-company DEV Group app');

  -- Staff keep their roles; super admins become admins of DEV and Digitell platform admins.
  insert into public.business_members (business_id, user_id, roles)
  select dev, s.user_id,
    array_agg(distinct (case s.role::text when 'super_admin' then 'admin' else s.role::text end)::public.business_role)
  from public.staff_roles s group by s.user_id;
  insert into public.platform_admins (user_id)
  select distinct user_id from public.staff_roles where role = 'super_admin';

  -- Everyone else signed up as a DEV customer, so they are linked as accepted customers.
  insert into public.business_customers (business_id, user_id, customer_type, source, joined_at)
  select dev, p.id, p.customer_type, 'migration', p.created_at
  from public.profiles p
  where not exists (select 1 from public.staff_roles s where s.user_id = p.id)
     or exists (select 1 from public.enquiries e where e.customer_id = p.id);

  -- These settings now live on the business.
  delete from public.app_config where key in ('company_details', 'payment_details', 'quotation_defaults');
end $$;

-- ---------------------------------------------------------------------------
-- business_id on every business-owned table
-- ---------------------------------------------------------------------------
do $$
declare
  t text;
  dev constant uuid := 'd0000000-0000-4000-8000-000000000001';
  has_dev boolean := exists (select 1 from public.businesses where id = 'd0000000-0000-4000-8000-000000000001');
begin
  foreach t in array array['categories', 'products', 'product_images', 'organizations', 'enquiries',
    'enquiry_items', 'quotations', 'quotation_items', 'commercial_events', 'orders', 'order_items',
    'order_events', 'payments', 'documents', 'conversations', 'messages', 'document_counters']
  loop
    execute format('alter table public.%I add column business_id uuid references public.businesses (id) on delete cascade', t);
    if has_dev then
      -- Triggers (audit, workflow guards, updated_at) are paused: this only labels existing rows.
      execute format('alter table public.%I disable trigger user', t);
      execute format('update public.%I set business_id = %L', t, dev);
      execute format('alter table public.%I enable trigger user', t);
    end if;
    execute format('alter table public.%I alter column business_id set not null', t);
    execute format('create index %I on public.%I (business_id)', t || '_business_idx', t);
  end loop;
end $$;

-- Purchases made on behalf of a buying business.
alter table public.enquiries add column buyer_business_id uuid references public.businesses (id),
  add check (buyer_business_id is distinct from business_id);
alter table public.quotations add column buyer_business_id uuid references public.businesses (id);
alter table public.orders add column buyer_business_id uuid references public.businesses (id);
create index enquiries_buyer_idx on public.enquiries (buyer_business_id) where buyer_business_id is not null;
create index orders_buyer_idx on public.orders (buyer_business_id) where buyer_business_id is not null;

alter table public.audit_logs add column business_id uuid references public.businesses (id) on delete set null;
create index audit_logs_business_idx on public.audit_logs (business_id, created_at);
update public.audit_logs set business_id = 'd0000000-0000-4000-8000-000000000001'
  where entity_type = 'product' and exists (select 1 from public.businesses where id = 'd0000000-0000-4000-8000-000000000001');

-- Numbers: one counter per business, kind and year.
alter table public.document_counters drop constraint document_counters_pkey;
update public.document_counters set kind = case kind when 'ENQ' then 'enquiry' when 'Q' then 'quotation' when 'DG' then 'order' else kind end;
alter table public.document_counters add primary key (business_id, kind, year);

-- Uniqueness and links stay inside one business.
alter table public.categories drop constraint categories_slug_key;
alter table public.categories add unique (business_id, slug), add unique (business_id, id);

alter table public.products drop constraint products_sku_key, drop constraint products_category_id_fkey;
alter table public.products add unique (business_id, sku), add unique (business_id, id),
  add foreign key (business_id, category_id) references public.categories (business_id, id);

alter table public.product_images drop constraint product_images_product_id_fkey;
alter table public.product_images
  add foreign key (business_id, product_id) references public.products (business_id, id) on delete cascade;

alter table public.organizations add unique (business_id, id);

alter table public.enquiries drop constraint enquiries_enquiry_number_key, drop constraint enquiries_organization_id_fkey;
alter table public.enquiries add unique (business_id, enquiry_number), add unique (business_id, id),
  add foreign key (business_id, organization_id) references public.organizations (business_id, id);

alter table public.enquiry_items drop constraint enquiry_items_enquiry_id_fkey, drop constraint enquiry_items_product_id_fkey;
alter table public.enquiry_items
  add foreign key (business_id, enquiry_id) references public.enquiries (business_id, id) on delete cascade,
  add foreign key (business_id, product_id) references public.products (business_id, id) on delete set null (product_id);

alter table public.quotations drop constraint quotations_quotation_number_version_key,
  drop constraint quotations_enquiry_id_fkey, drop constraint quotations_organization_id_fkey;
alter table public.quotations add unique (business_id, quotation_number, version), add unique (business_id, id),
  add foreign key (business_id, enquiry_id) references public.enquiries (business_id, id),
  add foreign key (business_id, organization_id) references public.organizations (business_id, id);

alter table public.quotation_items drop constraint quotation_items_quotation_id_fkey, drop constraint quotation_items_product_id_fkey;
alter table public.quotation_items
  add foreign key (business_id, quotation_id) references public.quotations (business_id, id) on delete cascade,
  add foreign key (business_id, product_id) references public.products (business_id, id) on delete set null (product_id);

alter table public.commercial_events drop constraint commercial_events_enquiry_id_fkey, drop constraint commercial_events_quotation_id_fkey;
alter table public.commercial_events
  add foreign key (business_id, enquiry_id) references public.enquiries (business_id, id) on delete cascade,
  add foreign key (business_id, quotation_id) references public.quotations (business_id, id) on delete cascade;

alter table public.orders drop constraint orders_order_number_key, drop constraint orders_enquiry_id_fkey,
  drop constraint orders_quotation_id_fkey, drop constraint orders_organization_id_fkey;
alter table public.orders add unique (business_id, order_number), add unique (business_id, id),
  add foreign key (business_id, enquiry_id) references public.enquiries (business_id, id),
  add foreign key (business_id, quotation_id) references public.quotations (business_id, id),
  add foreign key (business_id, organization_id) references public.organizations (business_id, id);

alter table public.order_items drop constraint order_items_order_id_fkey, drop constraint order_items_product_id_fkey;
alter table public.order_items
  add foreign key (business_id, order_id) references public.orders (business_id, id) on delete cascade,
  add foreign key (business_id, product_id) references public.products (business_id, id) on delete set null (product_id);

alter table public.order_events drop constraint order_events_order_id_fkey;
alter table public.order_events
  add foreign key (business_id, order_id) references public.orders (business_id, id) on delete cascade;

alter table public.payments drop constraint payments_order_id_fkey;
alter table public.payments
  add foreign key (business_id, order_id) references public.orders (business_id, id) on delete cascade;

alter table public.documents drop constraint documents_owner_type_check;
alter table public.documents add check (owner_type in ('enquiry', 'order', 'business'));

drop index public.conversations_subject_key;
create unique index conversations_subject_key on public.conversations
  (business_id, customer_id, subject_type, coalesce(subject_id, '00000000-0000-0000-0000-000000000000'));
alter table public.conversations add unique (business_id, id);
create index conversations_business_recent_idx on public.conversations (business_id, last_message_at desc nulls last);

alter table public.messages drop constraint messages_conversation_id_fkey;
alter table public.messages
  add foreign key (business_id, conversation_id) references public.conversations (business_id, id) on delete cascade;

-- Useful for staff lists and changes-since sync on slow connections.
create index products_business_status_idx on public.products (business_id, status);
create index products_business_updated_idx on public.products (business_id, updated_at);
create index categories_business_updated_idx on public.categories (business_id, updated_at);
create index enquiries_business_status_idx on public.enquiries (business_id, status, submitted_at desc);
create index orders_business_status_idx on public.orders (business_id, status, created_at desc);
create index payments_business_status_idx on public.payments (business_id, status);

-- Hindi (and later other languages) for catalogue text:
-- translations = {"hi": {"name": "...", "description": "...", "key_features": ["..."]}}
alter table public.categories add column translations jsonb not null default '{}' check (jsonb_typeof(translations) = 'object');
alter table public.products add column translations jsonb not null default '{}' check (jsonb_typeof(translations) = 'object');

-- ---------------------------------------------------------------------------
-- business_id is set by the database and never changes.
-- With arguments (parent table, parent column) the value is copied from the parent row.
-- ---------------------------------------------------------------------------
create or replace function public.inherit_business_id()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  parent uuid;
  b uuid;
begin
  if tg_op = 'UPDATE' then
    if new.business_id is distinct from old.business_id then
      perform public.fail('tenancy.business_locked', 'A record can''t move to another business.', '42501');
    end if;
    return new;
  end if;
  if tg_nargs = 2 then
    parent := (to_jsonb(new) ->> tg_argv[1])::uuid;
    execute format('select business_id from public.%I where id = $1', tg_argv[0]) into b using parent;
    if b is null then
      perform public.fail('tenancy.parent_missing', 'That record no longer exists.', '22023');
    end if;
    new.business_id := b;
  elsif new.business_id is null then
    perform public.fail('tenancy.business_required', 'Choose a business first.', '22023');
  end if;
  return new;
end $$;
revoke execute on function public.inherit_business_id() from public, anon, authenticated;

create trigger categories_business_id before insert or update on public.categories
  for each row execute function public.inherit_business_id();
create trigger products_business_id before insert or update on public.products
  for each row execute function public.inherit_business_id();
create trigger product_images_business_id before insert or update on public.product_images
  for each row execute function public.inherit_business_id('products', 'product_id');
create trigger organizations_business_id before insert or update on public.organizations
  for each row execute function public.inherit_business_id();
create trigger enquiries_business_id before insert or update on public.enquiries
  for each row execute function public.inherit_business_id();
create trigger enquiry_items_business_id before insert or update on public.enquiry_items
  for each row execute function public.inherit_business_id('enquiries', 'enquiry_id');
create trigger quotations_business_id before insert or update on public.quotations
  for each row execute function public.inherit_business_id();
create trigger quotation_items_business_id before insert or update on public.quotation_items
  for each row execute function public.inherit_business_id('quotations', 'quotation_id');
create trigger commercial_events_business_id before insert or update on public.commercial_events
  for each row execute function public.inherit_business_id('enquiries', 'enquiry_id');
create trigger orders_business_id before insert or update on public.orders
  for each row execute function public.inherit_business_id();
create trigger order_items_business_id before insert or update on public.order_items
  for each row execute function public.inherit_business_id('orders', 'order_id');
create trigger order_events_business_id before insert or update on public.order_events
  for each row execute function public.inherit_business_id('orders', 'order_id');
create trigger payments_business_id before insert or update on public.payments
  for each row execute function public.inherit_business_id('orders', 'order_id');
create trigger documents_business_id before insert or update on public.documents
  for each row execute function public.inherit_business_id();
create trigger conversations_business_id before insert or update on public.conversations
  for each row execute function public.inherit_business_id();
create trigger messages_business_id before insert or update on public.messages
  for each row execute function public.inherit_business_id('conversations', 'conversation_id');

-- A new or changed photo counts as a product change for changes-since sync.
create or replace function public.touch_product()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.products set updated_at = now() where id = coalesce(new.product_id, old.product_id);
  return null;
end $$;
create trigger product_images_touch after insert or update or delete on public.product_images
  for each row execute function public.touch_product();
revoke execute on function public.touch_product() from public, anon, authenticated;

-- Buyer organizations belong to one business, and their members are that business's customers.
create or replace function public.guard_org_member()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from public.organizations o
    join public.business_customers c on c.business_id = o.business_id and c.user_id = new.user_id
    where o.id = new.organization_id and c.status = 'active'
  ) then
    perform public.fail('org.member_not_customer', 'Only customers of this business can join the organization.', '42501');
  end if;
  return new;
end $$;
create trigger organization_members_guard before insert or update on public.organization_members
  for each row execute function public.guard_org_member();
revoke execute on function public.guard_org_member() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Numbering per business: ENQ-2026-0001, with the business's own prefixes.
-- ---------------------------------------------------------------------------
drop function public.next_document_number(text);
create or replace function public.next_document_number(b uuid, doc_kind text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  y int := extract(year from (now() at time zone 'Asia/Kolkata'))::int;
  n int;
  prefix text;
begin
  select coalesce(nullif(trim(x.number_prefixes ->> doc_kind), ''),
                  case doc_kind when 'enquiry' then 'ENQ' when 'quotation' then 'Q' else 'ORD' end)
    into prefix from public.businesses x where x.id = b;
  insert into public.document_counters (business_id, kind, year, last_value) values (b, doc_kind, y, 1)
  on conflict on constraint document_counters_pkey do update set last_value = public.document_counters.last_value + 1
  returning last_value into n;
  return prefix || '-' || y || '-' || lpad(n::text, 4, '0');
end $$;
revoke execute on function public.next_document_number(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Audit: product changes are recorded against their business.
-- ---------------------------------------------------------------------------
create or replace function public.audit_product_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    insert into public.audit_logs (business_id, action, entity_type, entity_id, after)
    values (new.business_id, 'PRODUCT_CREATED', 'product', new.id, to_jsonb(new));
  elsif new.listed_price is distinct from old.listed_price then
    insert into public.audit_logs (business_id, action, entity_type, entity_id, before, after)
    values (new.business_id, 'PRICE_CHANGED', 'product', new.id,
            jsonb_build_object('listed_price', old.listed_price),
            jsonb_build_object('listed_price', new.listed_price));
  elsif new.status is distinct from old.status and new.status = 'published' then
    insert into public.audit_logs (business_id, action, entity_type, entity_id, before, after)
    values (new.business_id, 'PRODUCT_PUBLISHED', 'product', new.id,
            jsonb_build_object('status', old.status), jsonb_build_object('status', new.status));
  else
    insert into public.audit_logs (business_id, action, entity_type, entity_id, before, after)
    values (new.business_id, 'PRODUCT_UPDATED', 'product', new.id, to_jsonb(old), to_jsonb(new));
  end if;
  return new;
end $$;

create or replace function public.audit_member_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.audit_logs (business_id, action, entity_type, entity_id, before, after)
  values (coalesce(new.business_id, old.business_id), 'STAFF_ROLES_CHANGED', 'profile', coalesce(new.user_id, old.user_id),
          case when tg_op <> 'INSERT' then jsonb_build_object('roles', old.roles, 'is_active', old.is_active) end,
          case when tg_op <> 'DELETE' then jsonb_build_object('roles', new.roles, 'is_active', new.is_active) end);
  return null;
end $$;
create trigger business_members_audit after insert or update or delete on public.business_members
  for each row execute function public.audit_member_change();
revoke execute on function public.audit_member_change() from public, anon, authenticated;

-- Only Digitell can disable an account.
create or replace function public.guard_profile_status()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status is distinct from old.status and not public.is_platform_admin() then
    raise exception 'Only Digitell can change account status' using errcode = '42501';
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Who may see a profile: themselves, Digitell, staff of a business the person works at,
-- or buys from (now or before). The onboarding migration adds people asking to join.
-- ---------------------------------------------------------------------------
create or replace function public.can_see_profile(u uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select u = auth.uid()
    or public.is_platform_admin()
    or exists (select 1 from public.business_members m where m.user_id = u and public.is_business_staff(m.business_id))
    or exists (select 1 from public.business_customers c where c.user_id = u and public.is_business_staff(c.business_id))
    or exists (select 1 from public.business_buyers bb join public.business_members m on m.business_id = bb.buyer_id
               where m.user_id = u and m.is_active and public.is_business_staff(bb.seller_id));
$$;

-- ---------------------------------------------------------------------------
-- Enquiries and quotations, scoped to the business they belong to
-- ---------------------------------------------------------------------------
create or replace function public.can_see_enquiry(e uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.enquiries x
    where x.id = e and (
      x.customer_id = auth.uid()
      or (x.organization_id is not null and public.is_org_member(x.organization_id))
      or (x.buyer_business_id is not null and public.is_purchaser_of(x.buyer_business_id))
      or public.is_business_staff(x.business_id)
    )
  );
$$;

-- Submit an enquiry from the basket. The basket holds products of one business, and the
-- enquiry goes to that business. details may also name business_id, which must match, and
-- buyer_business_id to buy on behalf of one of the caller's own businesses.
create or replace function public.submit_enquiry(details jsonb, items jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  b uuid;
  org uuid := nullif(details ->> 'organization_id', '')::uuid;
  addr uuid := nullif(details ->> 'delivery_address_id', '')::uuid;
  buyer uuid := nullif(details ->> 'buyer_business_id', '')::uuid;
  e uuid;
  it jsonb;
  p public.products;
  i int := 0;
begin
  if me is null then perform public.fail('auth.required', 'Sign in to send an enquiry.', '42501'); end if;
  if not exists (select 1 from public.profiles where id = me and status = 'active') then
    perform public.fail('auth.disabled', 'This account is disabled.', '42501');
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    perform public.fail('enquiry.empty', 'Add at least one product to the enquiry.', '22023');
  end if;
  if jsonb_array_length(items) > 100 then
    perform public.fail('enquiry.too_many_items', 'An enquiry can have up to 100 products.', '22023');
  end if;
  select x.business_id into b from public.products x where x.id = nullif(items -> 0 ->> 'product_id', '')::uuid;
  if b is null then
    perform public.fail('enquiry.product_unavailable', 'A product in your enquiry is no longer available. Remove it and try again.', '22023');
  end if;
  if nullif(details ->> 'business_id', '') is not null and (details ->> 'business_id')::uuid <> b then
    perform public.fail('enquiry.mixed_businesses', 'An enquiry can only include products from one business.', '22023');
  end if;
  if buyer is not null then
    if not public.buys_for(b, buyer) then
      perform public.fail('enquiry.not_purchaser', 'You can''t buy from this business for that business.', '42501');
    end if;
  elsif not public.is_person_customer(b) then
    perform public.fail('enquiry.not_customer', 'You can only send enquiries to businesses you are connected to.', '42501');
  end if;
  if coalesce(trim(details ->> 'contact_person'), '') = '' or coalesce(trim(details ->> 'phone'), '') = '' then
    perform public.fail('enquiry.contact_required', 'Enter a contact name and phone number.', '22023');
  end if;
  if org is not null and not (public.is_org_member(org)
      and exists (select 1 from public.organizations o where o.id = org and o.business_id = b)) then
    perform public.fail('enquiry.org_not_member', 'You are not a member of that organization.', '42501');
  end if;
  if addr is not null and not exists (
    select 1 from public.addresses a
    where a.id = addr and (a.user_id = me or (a.organization_id is not null and public.is_org_member(a.organization_id)))
  ) then
    perform public.fail('enquiry.address_not_yours', 'Choose one of your saved addresses.', '42501');
  end if;

  insert into public.enquiries (
    business_id, buyer_business_id, enquiry_number, customer_id, organization_id, project_name, contact_person, phone, email,
    project_location, delivery_address_id, required_by, requirements, notes,
    department, designation, procurement_reference, po_required
  ) values (
    b, buyer, public.next_document_number(b, 'enquiry'), me, org,
    nullif(trim(details ->> 'project_name'), ''),
    trim(details ->> 'contact_person'),
    trim(details ->> 'phone'),
    nullif(trim(details ->> 'email'), ''),
    nullif(trim(details ->> 'project_location'), ''),
    addr,
    nullif(details ->> 'required_by', '')::date,
    nullif(trim(details ->> 'requirements'), ''),
    nullif(trim(details ->> 'notes'), ''),
    nullif(trim(details ->> 'department'), ''),
    nullif(trim(details ->> 'designation'), ''),
    nullif(trim(details ->> 'procurement_reference'), ''),
    coalesce((details ->> 'po_required')::boolean, false)
  ) returning id into e;

  for it in select * from jsonb_array_elements(items) loop
    select * into p from public.products
    where id = nullif(it ->> 'product_id', '')::uuid and status = 'published' and business_id = b;
    if not found then
      perform public.fail('enquiry.product_unavailable', 'A product in your enquiry is no longer available. Remove it and try again.', '22023');
    end if;
    if coalesce((it ->> 'quantity')::numeric, 0) <= 0 then
      raise exception 'Enter a quantity for %.', p.name using errcode = '22023', hint = 'enquiry.quantity_required';
    end if;
    insert into public.enquiry_items (
      enquiry_id, product_id, product_name, sku, unit, listed_price, quantity,
      installation_required, notes, sort_order
    ) values (
      e, p.id, p.name, p.sku, p.unit,
      case when p.pricing_type = 'quote' then null else p.listed_price end,
      (it ->> 'quantity')::numeric,
      coalesce((it ->> 'installation_required')::boolean, false),
      nullif(trim(it ->> 'notes'), ''),
      i
    );
    i := i + 1;
  end loop;

  perform public.log_commercial_event(e, null, 'ENQUIRY_SUBMITTED');
  return e;
end $$;

create or replace function public.set_enquiry_status(e uuid, new_status public.enquiry_status, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.enquiries;
begin
  select * into x from public.enquiries where id = e for update;
  if not found then raise exception 'Enquiry not found.' using errcode = '22023'; end if;
  if not public.has_business_role(x.business_id, 'order_manager') then
    raise exception 'Only order managers can change an enquiry.' using errcode = '42501';
  end if;
  if new_status not in ('under_review', 'requirement_clarification', 'quote_preparation', 'rejected') then
    raise exception 'That status is set automatically.' using errcode = '22023';
  end if;
  if x.status in ('approved', 'converted_to_order', 'cancelled', 'rejected') then
    raise exception 'This enquiry is closed.' using errcode = '22023';
  end if;
  update public.enquiries set status = new_status, assigned_to = coalesce(assigned_to, auth.uid()) where id = e;
  perform public.log_commercial_event(e, null, 'ENQUIRY_' || upper(new_status::text), note);
end $$;

create or replace function public.create_quotation(e uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  x public.enquiries;
  q uuid;
  defaults jsonb;
begin
  select * into x from public.enquiries where id = e for update;
  if not found then raise exception 'Enquiry not found.' using errcode = '22023'; end if;
  if not public.has_business_role(x.business_id, 'order_manager') then
    raise exception 'Only order managers can prepare quotations.' using errcode = '42501';
  end if;
  if x.status in ('approved', 'converted_to_order', 'cancelled', 'rejected') then
    raise exception 'This enquiry is closed.' using errcode = '22023';
  end if;
  if exists (select 1 from public.quotations where enquiry_id = e and status = 'draft') then
    raise exception 'This enquiry already has a draft quotation.' using errcode = '22023';
  end if;
  if exists (select 1 from public.quotations where enquiry_id = e) then
    raise exception 'This enquiry already has a quotation. Create a revision of it instead.' using errcode = '22023';
  end if;
  select quotation_defaults into defaults from public.businesses where id = x.business_id;

  insert into public.quotations (business_id, quotation_number, enquiry_id, customer_id, organization_id, buyer_business_id,
    terms, valid_until)
  values (
    x.business_id, public.next_document_number(x.business_id, 'quotation'), e, x.customer_id, x.organization_id,
    x.buyer_business_id,
    defaults ->> 'terms',
    (now() at time zone 'Asia/Kolkata')::date + coalesce((defaults ->> 'validity_days')::int, 30)
  ) returning id into q;

  insert into public.quotation_items (quotation_id, product_id, description, sku, unit, quantity, unit_price, tax_rate, sort_order)
  select q, i.product_id, i.product_name, i.sku, i.unit, i.quantity, coalesce(i.listed_price, 0),
    coalesce(p.tax_rate, (defaults ->> 'gst_rate')::numeric, 18), i.sort_order
  from public.enquiry_items i
  left join public.products p on p.id = i.product_id
  where i.enquiry_id = e;

  update public.enquiries set status = 'quote_preparation', assigned_to = coalesce(assigned_to, auth.uid())
    where id = e and status <> 'quote_preparation';
  perform public.log_commercial_event(e, q, 'QUOTATION_CREATED');
  return q;
end $$;

create or replace function public.create_quotation_revision(q uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  old public.quotations;
  nq uuid;
  defaults jsonb;
begin
  select * into old from public.quotations where id = q for update;
  if not found then raise exception 'Quotation not found.' using errcode = '22023'; end if;
  if not public.has_business_role(old.business_id, 'order_manager') then
    raise exception 'Only order managers can prepare quotations.' using errcode = '42501';
  end if;
  if old.status in ('draft', 'approved', 'converted', 'cancelled', 'superseded') then
    raise exception 'This quotation can''t be revised.' using errcode = '22023';
  end if;
  if exists (select 1 from public.quotations where business_id = old.business_id
             and quotation_number = old.quotation_number and version > old.version) then
    raise exception 'A newer version already exists.' using errcode = '22023';
  end if;
  if exists (select 1 from public.enquiries where id = old.enquiry_id and status in ('cancelled', 'converted_to_order')) then
    raise exception 'This enquiry is closed.' using errcode = '22023';
  end if;
  select quotation_defaults into defaults from public.businesses where id = old.business_id;

  insert into public.quotations (
    business_id, quotation_number, version, enquiry_id, customer_id, organization_id, buyer_business_id, valid_until,
    discount, delivery, installation, other_charges, terms, notes
  ) values (
    old.business_id, old.quotation_number, old.version + 1, old.enquiry_id, old.customer_id, old.organization_id,
    old.buyer_business_id,
    (now() at time zone 'Asia/Kolkata')::date + coalesce((defaults ->> 'validity_days')::int, 30),
    old.discount, old.delivery, old.installation, old.other_charges, old.terms, old.notes
  ) returning id into nq;

  insert into public.quotation_items (quotation_id, product_id, description, sku, unit, quantity, unit_price, tax_rate, sort_order)
  select nq, product_id, description, sku, unit, quantity, unit_price, tax_rate, sort_order
  from public.quotation_items where quotation_id = q;

  update public.enquiries set status = 'quote_preparation' where id = old.enquiry_id;
  perform public.log_commercial_event(old.enquiry_id, nq, 'VERSION_CREATED', 'v' || (old.version + 1));
  return nq;
end $$;

create or replace function public.send_quotation(q uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.quotations;
begin
  select * into x from public.quotations where id = q for update;
  if not found then raise exception 'Quotation not found.' using errcode = '22023'; end if;
  if not public.has_business_role(x.business_id, 'order_manager') then
    raise exception 'Only order managers can send quotations.' using errcode = '42501';
  end if;
  if x.status <> 'draft' then raise exception 'This quotation has already been sent.' using errcode = '22023'; end if;
  if not exists (select 1 from public.quotation_items where quotation_id = q) then
    raise exception 'A quotation needs at least one item.' using errcode = '22023';
  end if;
  if exists (select 1 from public.quotation_items where quotation_id = q and unit_price = 0) then
    raise exception 'Every item needs a price before the quotation is sent.' using errcode = '22023';
  end if;
  if x.valid_until is null or x.valid_until < (now() at time zone 'Asia/Kolkata')::date then
    raise exception 'Set a valid-until date that is today or later.' using errcode = '22023';
  end if;

  perform set_config('devgroup.workflow', 'on', true);
  update public.quotations set status = 'superseded'
    where business_id = x.business_id and quotation_number = x.quotation_number and version < x.version
      and status in ('sent', 'viewed', 'revision_requested', 'rejected', 'expired');
  update public.quotations set status = 'sent', sent_at = now() where id = q;
  perform set_config('devgroup.workflow', 'off', true);
  update public.enquiries set status = 'quoted' where id = x.enquiry_id;
  perform public.log_commercial_event(x.enquiry_id, q, 'SENT', x.quotation_number || ' v' || x.version);
end $$;

create or replace function public.mark_quotation_viewed(q uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.quotations;
begin
  select * into x from public.quotations where id = q;
  if not found or not public.can_see_enquiry(x.enquiry_id)
     or (public.is_business_staff(x.business_id) and x.customer_id <> auth.uid()) then
    return;  -- staff opening it don't count as the customer viewing it
  end if;
  if x.status = 'sent' then
    perform set_config('devgroup.workflow', 'on', true);
    update public.quotations set status = 'viewed', viewed_at = now() where id = q;
    perform set_config('devgroup.workflow', 'off', true);
    perform public.log_commercial_event(x.enquiry_id, q, 'VIEWED');
  end if;
end $$;

-- A customer who left or was blocked can read their quotations but no longer answer them.
create or replace function public.can_answer_quotation(q public.quotations)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when q.buyer_business_id is not null then public.buys_for(q.business_id, q.buyer_business_id)
    else public.is_person_customer(q.business_id) and (
      q.customer_id = auth.uid()
      or (q.organization_id is not null and exists (
        select 1 from public.organization_members m
        where m.organization_id = q.organization_id and m.user_id = auth.uid()
          and m.role in ('owner', 'admin', 'approver'))))
  end;
$$;

-- ---------------------------------------------------------------------------
-- Orders, payments and documents
-- ---------------------------------------------------------------------------
create or replace function public.can_see_order(o uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.orders x
    where x.id = o and (
      x.customer_id = auth.uid()
      or (x.organization_id is not null and public.is_org_member(x.organization_id))
      or (x.buyer_business_id is not null and public.is_purchaser_of(x.buyer_business_id))
      or public.is_business_staff(x.business_id)
    )
  );
$$;

create or replace function public.can_pay_order(o uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.orders x
    where x.id = o and case
      when x.buyer_business_id is not null then public.buys_for(x.business_id, x.buyer_business_id)
      else public.is_person_customer(x.business_id) and (
        x.customer_id = auth.uid()
        or (x.organization_id is not null and exists (
          select 1 from public.organization_members m
          where m.organization_id = x.organization_id and m.user_id = auth.uid()
            and m.role in ('owner', 'admin', 'approver'))))
    end
  );
$$;

-- 'business' documents are the business's own papers (GST certificate, PAN) for review.
create or replace function public.can_see_owner(t text, id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case t
    when 'enquiry' then public.can_see_enquiry(id)
    when 'order' then public.can_see_order(id)
    when 'business' then public.is_business_admin(id) or public.is_platform_admin()
    else false
  end;
$$;

create or replace function public.owner_business(t text, id uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select case t
    when 'enquiry' then (select business_id from public.enquiries where enquiries.id = owner_business.id)
    when 'order' then (select business_id from public.orders where orders.id = owner_business.id)
    when 'business' then (select businesses.id from public.businesses where businesses.id = owner_business.id)
  end;
$$;
revoke execute on function public.owner_business(text, uuid) from public, anon, authenticated;

create or replace function public.create_order(q uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  x public.quotations;
  e public.enquiries;
  o uuid;
  addr text;
begin
  select * into x from public.quotations where id = q for update;
  if not found then raise exception 'Quotation not found.' using errcode = '22023'; end if;
  if not public.has_business_role(x.business_id, 'order_manager') then
    raise exception 'Only order managers can create orders.' using errcode = '42501';
  end if;
  if x.status <> 'approved' then
    raise exception 'Only an approved quotation can become an order.' using errcode = '22023';
  end if;
  select * into e from public.enquiries where id = x.enquiry_id;
  select concat_ws(', ', a.line1, a.line2, a.city, a.state, a.pincode) into addr
    from public.addresses a where a.id = e.delivery_address_id;

  insert into public.orders (business_id, order_number, enquiry_id, quotation_id, customer_id, organization_id,
    buyer_business_id, subtotal, tax, discount, delivery, installation, other_charges, grand_total, terms,
    project_name, project_location, delivery_address, created_by)
  values (x.business_id, public.next_document_number(x.business_id, 'order'), x.enquiry_id, x.id, x.customer_id,
    x.organization_id, x.buyer_business_id, x.subtotal, x.tax, x.discount, x.delivery, x.installation, x.other_charges, x.grand_total,
    x.terms, e.project_name, e.project_location, addr, auth.uid())
  returning id into o;

  insert into public.order_items (order_id, product_id, description, sku, unit, quantity, unit_price,
    tax_rate, line_total, line_tax, sort_order)
  select o, product_id, description, sku, unit, quantity, unit_price, tax_rate, line_total, line_tax, sort_order
    from public.quotation_items where quotation_id = q;

  perform set_config('devgroup.workflow', 'on', true);
  update public.quotations set status = 'converted' where id = q;
  perform set_config('devgroup.workflow', 'off', true);
  update public.enquiries set status = 'converted_to_order' where id = x.enquiry_id;
  perform public.log_commercial_event(x.enquiry_id, q, 'CONVERTED_TO_ORDER');
  perform public.log_order_event(o, 'CREATED', null, 'payment_pending');
  perform public.recalc_order_payment(o);
  return o;
end $$;

create or replace function public.set_order_status(o uuid, new_status public.order_status, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  cur public.order_status;
  b uuid;
begin
  select status, business_id into cur, b from public.orders where id = o for update;
  if not found then raise exception 'Order not found.' using errcode = '22023'; end if;
  if not (public.has_business_role(b, 'order_manager') or public.has_business_role(b, 'project_manager')) then
    raise exception 'Only order or project managers can update an order.' using errcode = '42501';
  end if;
  if not new_status = any (public.allowed_order_moves(cur)) then
    raise exception 'An order can''t move from % to %.', replace(cur::text, '_', ' '), replace(new_status::text, '_', ' ')
      using errcode = '22023';
  end if;
  if new_status in ('cancelled', 'disputed') and coalesce(trim(note), '') = '' then
    raise exception 'Add a note saying why.' using errcode = '22023';
  end if;
  update public.orders set status = new_status where id = o;
  perform public.log_order_event(o, 'STATUS', cur, new_status, note);
end $$;

create or replace function public.add_order_note(o uuid, note text, internal boolean default true)
returns void language plpgsql security definer set search_path = '' as $$
declare
  b uuid;
begin
  select business_id into b from public.orders where id = o;
  if b is null then raise exception 'Order not found.' using errcode = '22023'; end if;
  if not public.is_business_staff(b) then raise exception 'Only staff can add notes.' using errcode = '42501'; end if;
  if coalesce(trim(note), '') = '' then raise exception 'Write a note first.' using errcode = '22023'; end if;
  perform public.log_order_event(o, 'NOTE', null, null, note, internal);
end $$;

create or replace function public.add_document(
  owner_type text, owner_id uuid, document_type public.document_type, filename text,
  storage_path text, mime_type text, size_bytes int, visible_to_customer boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  d uuid;
  b uuid := public.owner_business(owner_type, owner_id);
  staff boolean := b is not null and public.is_business_staff(b);
begin
  if b is null or not public.can_see_owner(owner_type, owner_id) then
    raise exception 'You can''t add files here.' using errcode = '42501';
  end if;
  if owner_type = 'business' and not public.has_business_role(b, 'admin') then
    raise exception 'Only the business''s owner or admins can add its papers.' using errcode = '42501';
  end if;
  if not staff and document_type in ('INVOICE', 'QUOTATION_PDF', 'DELIVERY_DOCUMENT') then
    raise exception 'Only the business''s staff can add that kind of document.' using errcode = '42501';
  end if;
  if storage_path not like owner_type || '/' || owner_id || '/%' then
    raise exception 'The file is in the wrong place.' using errcode = '22023';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'documents' and name = storage_path) then
    raise exception 'Upload the file first.' using errcode = '22023';
  end if;
  insert into public.documents (business_id, owner_type, owner_id, document_type, filename, storage_path, mime_type,
    size_bytes, visible_to_customer)
  values (b, owner_type, owner_id, document_type, trim(filename), storage_path, mime_type, size_bytes,
    case when staff then visible_to_customer else true end)
  returning id into d;
  if owner_type = 'order' then
    perform public.log_order_event(owner_id, 'DOCUMENT', null, null, trim(filename), not (case when staff then visible_to_customer else true end));
  end if;
  return d;
end $$;

create or replace function public.submit_payment(
  o uuid, amount numeric, method public.payment_method, reference_number text,
  payment_date date, notes text default null, proof_document_id uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  x public.orders;
  p uuid;
  today date := (now() at time zone 'Asia/Kolkata')::date;
begin
  select * into x from public.orders where id = o for update;
  if not found or not (public.can_pay_order(o) or public.has_business_role(x.business_id, 'finance')) then
    raise exception 'Only the customer, or an organization admin or approver, can record a payment.' using errcode = '42501';
  end if;
  if x.status in ('cancelled', 'completed') then
    raise exception 'This order is closed.' using errcode = '22023';
  end if;
  if amount is null or amount <= 0 then raise exception 'Enter the amount paid.' using errcode = '22023'; end if;
  if amount > x.grand_total - x.paid_amount
      - coalesce((select sum(y.amount) from public.payments y where y.order_id = o and y.status = 'submitted'), 0) then
    raise exception 'That is more than the amount due (payments being checked included).' using errcode = '22023';
  end if;
  if payment_date is null or payment_date > today then
    raise exception 'Enter the date you paid (not a future date).' using errcode = '22023';
  end if;
  if method <> 'cash' and coalesce(trim(reference_number), '') = '' then
    raise exception 'Enter the transaction or cheque reference.' using errcode = '22023';
  end if;
  if proof_document_id is not null and not exists (
    select 1 from public.documents d where d.id = proof_document_id and d.owner_type = 'order' and d.owner_id = o
  ) then
    raise exception 'The proof must be a file on this order.' using errcode = '22023';
  end if;
  insert into public.payments (order_id, amount, method, reference_number, payment_date, notes, proof_document_id)
  values (o, round(amount, 2), method, nullif(trim(reference_number), ''), payment_date, nullif(trim(notes), ''), proof_document_id)
  returning id into p;
  perform public.log_order_event(o, 'PAYMENT_SUBMITTED', null, null,
    '₹' || to_char(round(amount, 2), 'FM99,99,99,99,990.00') || ' by ' || replace(method::text, '_', ' '));
  perform public.recalc_order_payment(o);
  return p;
end $$;

create or replace function public.review_payment(p uuid, decision text, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.payments;
begin
  if decision not in ('verify', 'reject') then raise exception 'Unknown decision.' using errcode = '22023'; end if;
  select * into x from public.payments where id = p for update;
  if not found then raise exception 'Payment not found.' using errcode = '22023'; end if;
  if not public.has_business_role(x.business_id, 'finance') then
    raise exception 'Only finance staff can verify payments.' using errcode = '42501';
  end if;
  if x.status <> 'submitted' then raise exception 'This payment has already been reviewed.' using errcode = '22023'; end if;
  if decision = 'reject' and coalesce(trim(note), '') = '' then
    raise exception 'Tell the customer why the payment was rejected.' using errcode = '22023';
  end if;
  update public.payments set
    status = case decision when 'verify' then 'verified' else 'rejected' end::public.payment_state,
    reviewed_by = auth.uid(), reviewed_at = now(), review_note = nullif(trim(note), '')
  where id = p;
  perform public.log_order_event(x.order_id,
    case decision when 'verify' then 'PAYMENT_VERIFIED' else 'PAYMENT_REJECTED' end, null, null,
    concat_ws(' · ', '₹' || to_char(x.amount, 'FM99,99,99,99,990.00'), nullif(trim(note), '')));
  perform public.recalc_order_payment(x.order_id);
end $$;

-- ---------------------------------------------------------------------------
-- Chat: a conversation is between one customer and one business's staff.
-- ---------------------------------------------------------------------------
create or replace function public.can_see_conversation(c uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.conversations x
    where x.id = c and (
      x.customer_id = auth.uid()
      or public.is_business_staff(x.business_id)
      or (x.subject_type <> 'general' and public.can_see_owner(x.subject_type, x.subject_id))
    )
  );
$$;

-- Staff can always write; the customer side only while linked to a live business.
create or replace function public.can_send_in_conversation(c uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.conversations x
    where x.id = c and (
      public.is_business_staff(x.business_id)
      or (public.can_see_conversation(c) and public.is_business_customer(x.business_id))
    )
  );
$$;

drop function public.open_conversation(text, uuid, uuid);
-- Finds or starts a conversation. A general chat needs the business; when it's left out,
-- the caller's only business is used.
create or replace function public.open_conversation(
  kind text default 'general', ref uuid default null, for_customer uuid default null, business uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  cust uuid;
  b uuid := business;
  c uuid;
begin
  if me is null then perform public.fail('auth.required', 'Sign in to chat.', '42501'); end if;
  if kind = 'general' then
    if ref is not null then perform public.fail('chat.general_has_subject', 'A general chat has no subject.', '22023'); end if;
    if b is null then
      if (select count(*) from public.business_customers where user_id = me and status = 'active') = 1
         and not exists (select 1 from public.business_members where user_id = me and is_active) then
        select business_id into b from public.business_customers where user_id = me and status = 'active';
      else
        perform public.fail('chat.business_required', 'Choose which business to chat with.', '22023');
      end if;
    end if;
    if for_customer is not null and for_customer <> me then
      if not public.is_business_staff(b) then
        perform public.fail('chat.not_allowed', 'You can''t open that chat.', '42501');
      end if;
      if not exists (select 1 from public.business_customers where business_id = b and user_id = for_customer) then
        perform public.fail('chat.not_a_customer', 'That person is not a customer of this business.', '22023');
      end if;
      cust := for_customer;
    else
      if not public.is_business_customer(b) then
        perform public.fail('chat.not_customer', 'You can only chat with businesses you are connected to.', '42501');
      end if;
      cust := me;
    end if;
  elsif kind in ('enquiry', 'order') then
    if ref is null or not public.can_see_owner(kind, ref) then
      perform public.fail('chat.not_allowed', 'You can''t open that chat.', '42501');
    end if;
    if kind = 'enquiry' then
      select e.customer_id, e.business_id into cust, b from public.enquiries e where e.id = ref;
    else
      select o.customer_id, o.business_id into cust, b from public.orders o where o.id = ref;
    end if;
    if business is not null and business <> b then
      perform public.fail('chat.wrong_business', 'That belongs to another business.', '22023');
    end if;
  else
    perform public.fail('chat.unknown_subject', 'Unknown chat subject.', '22023');
  end if;

  insert into public.conversations (business_id, customer_id, subject_type, subject_id)
  values (b, cust, kind, ref)
  on conflict (business_id, customer_id, subject_type, coalesce(subject_id, '00000000-0000-0000-0000-000000000000')) do nothing
  returning id into c;
  if c is null then
    select x.id into c from public.conversations x
    where x.business_id = b and x.customer_id = cust and x.subject_type = kind and x.subject_id is not distinct from ref;
  end if;
  return c;
end $$;

create or replace function public.send_message(
  c uuid, body text default null, attachment_path text default null, attachment_name text default null,
  attachment_mime text default null, attachment_size int default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  m uuid;
  b text := nullif(trim(body), '');
  preview text;
begin
  if not public.can_send_in_conversation(c) then
    perform public.fail('chat.cannot_send', 'You can''t send messages here.', '42501');
  end if;
  if b is null and attachment_path is null then
    perform public.fail('chat.empty', 'Write a message or attach a file.', '22023');
  end if;
  if length(b) > 4000 then
    perform public.fail('chat.too_long', 'That message is too long. Keep it under 4,000 characters.', '22023');
  end if;
  if attachment_path is not null then
    if attachment_path not like 'conversation/' || c || '/%' then
      perform public.fail('upload.wrong_place', 'The file is in the wrong place.', '22023');
    end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = 'documents' and o.name = attachment_path) then
      perform public.fail('upload.missing', 'Upload the file first.', '22023');
    end if;
    if nullif(trim(attachment_name), '') is null then
      perform public.fail('upload.name_required', 'The file needs a name.', '22023');
    end if;
  end if;

  insert into public.messages (conversation_id, body, attachment_path, attachment_name, attachment_mime, attachment_size)
  values (c, b, attachment_path, case when attachment_path is null then null else trim(attachment_name) end,
    attachment_mime, attachment_size)
  returning id into m;

  preview := coalesce(left(regexp_replace(b, '\s+', ' ', 'g'), 120), '📎 ' || trim(attachment_name));
  update public.conversations
     set last_message_at = clock_timestamp(), last_message_preview = preview, last_sender_id = auth.uid()
   where id = c;
  perform public.mark_conversation_read(c);
  return m;
end $$;

drop function public.list_conversations();
-- The chat list. Pass a business to see one business (staff screens); leave it out for the
-- customer's combined list across every business they use.
create or replace function public.list_conversations(business uuid default null)
returns table (
  id uuid, business_id uuid, business_name text, business_logo text, customer_id uuid, customer_name text,
  subject_type text, subject_id uuid, subject_number text,
  last_message_at timestamptz, last_message_preview text, last_sender_id uuid, unread int)
language sql stable security definer set search_path = '' as $$
  select x.id, x.business_id, bz.name, bz.logo_path, x.customer_id,
    coalesce(nullif(bc.display_name, ''), nullif(p.full_name, ''), p.phone, p.email),
    x.subject_type, x.subject_id,
    case x.subject_type
      when 'enquiry' then (select e.enquiry_number from public.enquiries e where e.id = x.subject_id)
      when 'order' then (select o.order_number from public.orders o where o.id = x.subject_id)
    end,
    x.last_message_at, x.last_message_preview, x.last_sender_id,
    (select count(*)::int from public.messages m
      where m.conversation_id = x.id and m.sender_id <> auth.uid()
        and m.created_at > coalesce((select r.last_read_at from public.conversation_reads r
                                     where r.conversation_id = x.id and r.user_id = auth.uid()), '-infinity'))
  from public.conversations x
  join public.businesses bz on bz.id = x.business_id
  join public.profiles p on p.id = x.customer_id
  left join public.business_customers bc on bc.business_id = x.business_id and bc.user_id = x.customer_id
    and public.is_business_staff(x.business_id)
  where (list_conversations.business is null or x.business_id = list_conversations.business)
    and public.can_see_conversation(x.id)
    and (x.last_message_at is not null or x.customer_id = auth.uid())
  order by x.last_message_at desc nulls last, x.created_at desc
  limit 300;
$$;

-- ---------------------------------------------------------------------------
-- Access rules: every policy is rebuilt around the business.
-- ---------------------------------------------------------------------------
do $$
declare
  r record;
begin
  for r in select policyname, tablename from pg_policies where schemaname = 'public' loop
    execute format('drop policy %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;
drop policy if exists product_images_upload on storage.objects;
drop policy if exists product_images_replace on storage.objects;
drop policy if exists product_images_remove on storage.objects;
drop policy if exists product_images_staff_read on storage.objects;
drop policy if exists documents_upload on storage.objects;
drop policy if exists documents_read on storage.objects;

alter table public.platform_admins enable row level security;
alter table public.businesses enable row level security;
alter table public.business_kyc enable row level security;
alter table public.business_events enable row level security;
alter table public.business_members enable row level security;
alter table public.business_customers enable row level security;
alter table public.business_buyers enable row level security;

-- People
create policy profiles_select on public.profiles for select to authenticated using (public.can_see_profile(id));
create policy profiles_update_self on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());
create policy profiles_update_admin on public.profiles for update to authenticated
  using (public.is_platform_admin()) with check (public.is_platform_admin());
create policy platform_admins_select on public.platform_admins for select to authenticated
  using (user_id = auth.uid() or public.is_platform_admin());

-- Businesses: their staff, their customers (any link status) and Digitell see the business.
create policy businesses_select on public.businesses for select to authenticated
  using (public.is_business_staff(id) or public.is_linked_customer(id) or public.is_platform_admin()
         or exists (select 1 from public.business_buyers bb where bb.buyer_id = id and public.is_business_staff(bb.seller_id)));
create policy businesses_update on public.businesses for update to authenticated
  using (public.has_business_role(id, 'admin')) with check (public.has_business_role(id, 'admin'));
create policy business_kyc_select on public.business_kyc for select to authenticated
  using (public.is_business_admin(business_id) or public.is_platform_admin());
create policy business_kyc_update on public.business_kyc for update to authenticated
  using (public.has_business_role(business_id, 'admin')
         and exists (select 1 from public.businesses x where x.id = business_id and x.status in ('applied', 'needs_info')))
  with check (public.has_business_role(business_id, 'admin'));
create policy business_events_select on public.business_events for select to authenticated
  using (public.is_business_admin(business_id) or public.is_platform_admin());
create policy business_members_select on public.business_members for select to authenticated
  using (user_id = auth.uid() or public.is_business_staff(business_id) or public.is_platform_admin());
-- Customer links and the business's notes on them: that business's staff only.
-- Customers reach their own links through my_context().
create policy business_customers_select on public.business_customers for select to authenticated
  using (public.is_business_staff(business_id));
create policy business_customers_update on public.business_customers for update to authenticated
  using (public.has_business_role(business_id, 'order_manager') or public.has_business_role(business_id, 'support_agent'))
  with check (public.has_business_role(business_id, 'order_manager') or public.has_business_role(business_id, 'support_agent'));

-- Buying businesses: the seller's staff see and annotate them; the buyer's owner and admins see the link.
create policy business_buyers_select on public.business_buyers for select to authenticated
  using (public.is_business_staff(seller_id) or public.is_business_admin(buyer_id));
create policy business_buyers_update on public.business_buyers for update to authenticated
  using (public.has_business_role(seller_id, 'order_manager') or public.has_business_role(seller_id, 'support_agent'))
  with check (public.has_business_role(seller_id, 'order_manager') or public.has_business_role(seller_id, 'support_agent'));

-- Buyer organizations (per business)
create policy organizations_select on public.organizations for select to authenticated
  using (public.is_org_member(id) or public.is_business_staff(business_id));
create policy organizations_insert on public.organizations for insert to authenticated
  with check (created_by = auth.uid() and public.is_business_customer(business_id));
create policy organizations_update on public.organizations for update to authenticated
  using (public.is_org_admin(id)) with check (public.is_org_admin(id));
create policy org_members_select on public.organization_members for select to authenticated
  using (public.is_org_member(organization_id)
         or exists (select 1 from public.organizations o where o.id = organization_id and public.is_business_staff(o.business_id)));
create policy org_members_write on public.organization_members for all to authenticated
  using (public.is_org_admin(organization_id)) with check (public.is_org_admin(organization_id));

-- Addresses: a person's own; staff see only addresses used on enquiries sent to them.
create policy addresses_select on public.addresses for select to authenticated
  using (user_id = auth.uid() or public.is_org_member(organization_id)
         or exists (select 1 from public.enquiries e where e.delivery_address_id = addresses.id and public.is_business_staff(e.business_id)));
create policy addresses_write on public.addresses for all to authenticated
  using (user_id = auth.uid() or public.is_org_admin(organization_id))
  with check (user_id = auth.uid() or public.is_org_admin(organization_id));

-- Catalogue: staff of the business, and its active customers for what is on sale.
create policy categories_select on public.categories for select to authenticated
  using (public.is_business_staff(business_id) or (is_active and public.is_business_customer(business_id)));
create policy categories_write on public.categories for all to authenticated
  using (public.has_business_role(business_id, 'catalog_admin')) with check (public.has_business_role(business_id, 'catalog_admin'));
create policy products_select on public.products for select to authenticated
  using (public.is_business_staff(business_id)
         or (status in ('published', 'temporarily_unavailable') and public.is_business_customer(business_id)));
create policy products_write on public.products for all to authenticated
  using (public.has_business_role(business_id, 'catalog_admin')) with check (public.has_business_role(business_id, 'catalog_admin'));
create policy product_images_select on public.product_images for select to authenticated
  using (public.is_business_staff(business_id) or (public.is_business_customer(business_id) and exists (
    select 1 from public.products p where p.id = product_id and p.status in ('published', 'temporarily_unavailable'))));
create policy product_images_write on public.product_images for all to authenticated
  using (public.has_business_role(business_id, 'catalog_admin')) with check (public.has_business_role(business_id, 'catalog_admin'));
revoke select on public.categories, public.products, public.product_images from anon;

-- Platform config and audit
create policy app_config_select on public.app_config for select to authenticated using (true);
create policy app_config_write on public.app_config for all to authenticated
  using (public.is_platform_admin()) with check (public.is_platform_admin());
create policy audit_logs_select on public.audit_logs for select to authenticated
  using (public.is_platform_admin() or (business_id is not null and public.is_business_admin(business_id)));

-- Enquiries and quotations
create policy enquiries_select on public.enquiries for select to authenticated
  using (customer_id = auth.uid() or (organization_id is not null and public.is_org_member(organization_id))
         or (buyer_business_id is not null and public.is_purchaser_of(buyer_business_id))
         or public.is_business_staff(business_id));
create policy enquiry_items_select on public.enquiry_items for select to authenticated
  using (public.can_see_enquiry(enquiry_id));
create policy quotations_select on public.quotations for select to authenticated
  using (public.is_business_staff(business_id) or (status <> 'draft' and public.can_see_enquiry(enquiry_id)));
create policy quotations_staff_write on public.quotations for update to authenticated
  using (public.has_business_role(business_id, 'order_manager')) with check (public.has_business_role(business_id, 'order_manager'));
create policy quotations_staff_delete on public.quotations for delete to authenticated
  using (public.has_business_role(business_id, 'order_manager'));
create policy quotation_items_select on public.quotation_items for select to authenticated
  using (public.is_business_staff(business_id) or exists (
    select 1 from public.quotations q where q.id = quotation_id and q.status <> 'draft' and public.can_see_enquiry(q.enquiry_id)));
create policy quotation_items_staff_write on public.quotation_items for all to authenticated
  using (public.has_business_role(business_id, 'order_manager')) with check (public.has_business_role(business_id, 'order_manager'));
create policy commercial_events_select on public.commercial_events for select to authenticated
  using (public.can_see_enquiry(enquiry_id));

-- Orders, payments, documents
create policy orders_select on public.orders for select to authenticated using (public.can_see_order(id));
create policy orders_staff_update on public.orders for update to authenticated
  using (public.has_business_role(business_id, 'order_manager')) with check (public.has_business_role(business_id, 'order_manager'));
create policy order_items_select on public.order_items for select to authenticated using (public.can_see_order(order_id));
create policy order_events_select on public.order_events for select to authenticated
  using (public.can_see_order(order_id) and (not internal or public.is_business_staff(business_id)));
create policy payments_select on public.payments for select to authenticated using (public.can_see_order(order_id));
create policy documents_select on public.documents for select to authenticated
  using (public.can_see_owner(owner_type, owner_id)
         and (visible_to_customer or owner_type = 'business' or public.is_business_staff(business_id)));

-- Chat
create policy conversations_select on public.conversations for select to authenticated
  using (public.can_see_conversation(id));
create policy messages_select on public.messages for select to authenticated
  using (public.can_see_conversation(conversation_id));
create policy conversation_reads_select on public.conversation_reads for select to authenticated
  using (user_id = auth.uid());

-- ---------------------------------------------------------------------------
-- Storage
-- ---------------------------------------------------------------------------
-- Product photos: <business id>/<anything>. Photos uploaded before Digitell keep their old
-- path and stay editable by the catalogue admins of the business that uses them.
create or replace function public.storage_business(name text)
returns uuid language sql immutable set search_path = '' as $$
  select case when split_part(name, '/', 1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              then split_part(name, '/', 1)::uuid end;
$$;
create or replace function public.can_edit_product_photo(name text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(public.has_business_role(public.storage_business(name), 'catalog_admin'), false)
    or exists (select 1 from public.product_images i
               where i.storage_path = name and public.has_business_role(i.business_id, 'catalog_admin'));
$$;
create policy product_images_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'product-images' and public.has_business_role(public.storage_business(name), 'catalog_admin'));
create policy product_images_replace on storage.objects for update to authenticated
  using (bucket_id = 'product-images' and public.can_edit_product_photo(name))
  with check (bucket_id = 'product-images' and public.can_edit_product_photo(name));
create policy product_images_remove on storage.objects for delete to authenticated
  using (bucket_id = 'product-images' and public.can_edit_product_photo(name));
create policy product_images_staff_read on storage.objects for select to authenticated
  using (bucket_id = 'product-images' and public.can_edit_product_photo(name));

-- Business logos: public images under <business id>/, managed by the owner and admins.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('business-assets', 'business-assets', true, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = excluded.public, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
create policy business_assets_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'business-assets' and public.has_business_role(public.storage_business(name), 'admin'));
create policy business_assets_replace on storage.objects for update to authenticated
  using (bucket_id = 'business-assets' and public.has_business_role(public.storage_business(name), 'admin'))
  with check (bucket_id = 'business-assets' and public.has_business_role(public.storage_business(name), 'admin'));
create policy business_assets_remove on storage.objects for delete to authenticated
  using (bucket_id = 'business-assets' and public.has_business_role(public.storage_business(name), 'admin'));
create policy business_assets_read on storage.objects for select to authenticated
  using (bucket_id = 'business-assets' and public.has_business_role(public.storage_business(name), 'admin'));

-- Private documents: <enquiry|order|business|conversation>/<id>/<file>.
create policy documents_upload on storage.objects for insert to authenticated
  with check (
    bucket_id = 'documents'
    and split_part(name, '/', 2) ~ '^[0-9a-f-]{36}$'
    and (
      (split_part(name, '/', 1) in ('enquiry', 'order')
        and public.can_see_owner(split_part(name, '/', 1), split_part(name, '/', 2)::uuid))
      or (split_part(name, '/', 1) = 'business'
        and public.has_business_role(split_part(name, '/', 2)::uuid, 'admin'))
      or (split_part(name, '/', 1) = 'conversation'
        and public.can_send_in_conversation(split_part(name, '/', 2)::uuid))
    )
  );
create policy documents_read on storage.objects for select to authenticated
  using (
    bucket_id = 'documents' and (
      owner = auth.uid()
      or exists (
        select 1 from public.documents d
        where d.storage_path = name
          and public.can_see_owner(d.owner_type, d.owner_id)
          and (d.visible_to_customer or d.owner_type = 'business' or public.is_business_staff(d.business_id))
      )
      or exists (
        select 1 from public.messages m
        where m.attachment_path = name and public.can_see_conversation(m.conversation_id)
      )
    )
  );

-- ---------------------------------------------------------------------------
-- Table and function rights
-- ---------------------------------------------------------------------------
grant select on public.platform_admins, public.businesses, public.business_kyc, public.business_events,
  public.business_members, public.business_customers to authenticated;
-- What a business's owner and admins edit directly. Status, owner and plan change only
-- through the review and ownership functions.
grant update (name, legal_name, category, description, phone, email, address_line1, address_line2, city, state,
  pincode, gstin, logo_path, brand_color, default_locale, number_prefixes, quotation_defaults, payment_details)
  on public.businesses to authenticated;
grant update (pan, registration_type, note_for_reviewer) on public.business_kyc to authenticated;
grant update (customer_type, display_name, tags, notes, internal_ref, credit_days)
  on public.business_customers, public.business_buyers to authenticated;
grant select on public.business_buyers to authenticated;
-- staff_roles is gone; these grants stay as they were for the other tables.

-- Legal name and GSTIN are checked at approval, so a live business can't change them alone.
create or replace function public.guard_business_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if current_setting('digitell.workflow', true) = 'on' then return new; end if;
  if new.status = 'active' and (new.legal_name is distinct from old.legal_name or new.gstin is distinct from old.gstin) then
    perform public.fail('business.legal_locked', 'Ask Digitell support to change the legal name or GSTIN of an approved business.', '42501');
  end if;
  return new;
end $$;
create trigger businesses_guard before update on public.businesses
  for each row execute function public.guard_business_change();
revoke execute on function public.guard_business_change() from public, anon, authenticated;

revoke execute on function
  public.my_verified_phone(), public.my_verified_email(), public.is_platform_admin(),
  public.is_business_staff(uuid), public.has_business_role(uuid, public.business_role), public.is_business_admin(uuid),
  public.is_business_owner(uuid), public.is_business_customer(uuid), public.is_linked_customer(uuid),
  public.is_person_customer(uuid), public.buys_for(uuid, uuid), public.is_purchaser_of(uuid),
  public.can_see_profile(uuid), public.can_send_in_conversation(uuid), public.can_edit_product_photo(text),
  public.open_conversation(text, uuid, uuid, uuid), public.list_conversations(uuid)
  from public, anon;
grant execute on function
  public.my_verified_phone(), public.my_verified_email(), public.is_platform_admin(),
  public.is_business_staff(uuid), public.has_business_role(uuid, public.business_role), public.is_business_admin(uuid),
  public.is_business_owner(uuid), public.is_business_customer(uuid), public.is_linked_customer(uuid),
  public.is_person_customer(uuid), public.buys_for(uuid, uuid), public.is_purchaser_of(uuid),
  public.can_see_profile(uuid), public.can_send_in_conversation(uuid), public.can_edit_product_photo(text),
  public.open_conversation(text, uuid, uuid, uuid), public.list_conversations(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- The single-company staff model is retired.
-- ---------------------------------------------------------------------------
drop table public.staff_roles;
drop function public.audit_staff_role_change();
drop function public.has_role(public.staff_role);
drop function public.is_staff();
drop type public.staff_role;
