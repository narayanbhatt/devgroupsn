-- Digitell, part 2: how businesses and customers get on.
--
-- Businesses
-- * Anyone signed in can apply to register a business (apply_for_business). They become its
--   owner straight away and can build the catalogue and invite staff while Digitell reviews it.
-- * A Digitell platform admin approves, asks for more information, rejects, suspends or
--   reinstates it (review_business). Only an approved ("active") business can take customers.
--
-- Customers
-- * Customers can't sign themselves up to a business. A customer link is created only when:
--   1. the person accepts an invite a business sent to their phone or email (accept_invite), or
--   2. the person uses a business's invite link or QR code (join_with_code), and, when the link
--      asks for it, a member of staff approves the request (review_join_request).
-- * Until then the business sees only what it typed into the invite. Inviting a number never
--   tells the business whether that person already uses Digitell or other businesses.
-- * A business can be a customer too. When a customer invite or link is accepted, the person
--   can accept for one of the businesses they own or run instead of for themselves. A customer
--   who registers their own business can bring along the suppliers they already buy from
--   (apply_for_business with bring_suppliers, or buy_as_business later).
-- * A customer can leave a business; a business can block a customer. Either way the history
--   stays readable, but no new enquiries, payments or messages.
--
-- Low bandwidth
-- * my_context() gives the app everything it needs at start-up in one call.
-- * catalog_sync() returns only what changed since the last sync, in the person's language.
-- * Invite messages are queued in notification_outbox (with the language to use) for an
--   SMS or WhatsApp sender to deliver.

create type public.invite_kind as enum ('customer', 'staff');
create type public.invite_status as enum ('pending', 'accepted', 'declined', 'revoked', 'expired');
create type public.join_request_status as enum ('pending', 'approved', 'rejected', 'cancelled');

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table public.invites (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  kind public.invite_kind not null,
  phone text check (phone is null or phone ~ '^\+[0-9]{8,15}$'),
  email text check (email is null or email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  -- What the business typed. Becomes the business's notes on the customer when accepted.
  name text check (name is null or length(name) <= 200),
  customer_type public.customer_type,
  roles public.business_role[] not null default '{}',
  note text check (note is null or length(note) <= 1000),
  locale text not null default 'en' check (locale in ('en', 'hi')),
  status public.invite_status not null default 'pending',
  invited_by uuid default auth.uid() references public.profiles (id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days',
  last_sent_at timestamptz not null default now(),
  send_count int not null default 1,
  responded_at timestamptz,
  accepted_by uuid references public.profiles (id),
  check (phone is not null or email is not null),
  check ((kind = 'staff') = (cardinality(roles) > 0))
);
create unique index invites_pending_phone_key on public.invites (business_id, kind, phone)
  where status = 'pending' and phone is not null;
create unique index invites_pending_email_key on public.invites (business_id, kind, email)
  where status = 'pending' and email is not null;
create index invites_phone_idx on public.invites (phone) where status = 'pending';
create index invites_email_idx on public.invites (email) where status = 'pending';
create index invites_business_idx on public.invites (business_id, created_at desc);

-- Link or QR code a business prints at the counter or shares in a WhatsApp group.
create table public.invite_links (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  code text not null unique check (code ~ '^[A-Z2-9]{8}$'),
  label text check (label is null or length(label) <= 80),
  requires_approval boolean not null default true,
  max_uses int check (max_uses is null or max_uses > 0),
  use_count int not null default 0,
  expires_at timestamptz,
  revoked_at timestamptz,
  created_by uuid default auth.uid() references public.profiles (id),
  created_at timestamptz not null default now()
);
create index invite_links_business_idx on public.invite_links (business_id);

create table public.join_requests (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  link_id uuid references public.invite_links (id) on delete set null,
  user_id uuid not null references public.profiles (id) on delete cascade,
  -- Set when the person asks on behalf of one of their businesses.
  buyer_business_id uuid references public.businesses (id) on delete cascade,
  message text check (message is null or length(message) <= 500),
  status public.join_request_status not null default 'pending',
  decided_by uuid references public.profiles (id),
  decided_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index join_requests_pending_key on public.join_requests (business_id, user_id) where status = 'pending';
create index join_requests_business_idx on public.join_requests (business_id, status, created_at desc);

-- Messages waiting to be sent by SMS, WhatsApp, email or push. A server-side sender (Edge
-- Function with the service role) drains it; the app can't read or write it.
create table public.notification_outbox (
  id uuid primary key default gen_random_uuid(),
  business_id uuid references public.businesses (id) on delete cascade,
  channel text not null check (channel in ('sms', 'whatsapp', 'email', 'push')),
  to_user uuid references public.profiles (id) on delete cascade,
  to_phone text,
  to_email text,
  template text not null,
  locale text not null default 'en' check (locale in ('en', 'hi')),
  params jsonb not null default '{}',
  status text not null default 'queued' check (status in ('queued', 'sent', 'failed', 'cancelled')),
  attempts int not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  check (to_user is not null or to_phone is not null or to_email is not null)
);
create index notification_outbox_queued_idx on public.notification_outbox (created_at) where status = 'queued';

create or replace function public.queue_notification(
  b uuid, channel text, template text, locale text, params jsonb,
  to_user uuid default null, to_phone text default null, to_email text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.notification_outbox (business_id, channel, template, locale, params, to_user, to_phone, to_email)
  values (b, channel, template, coalesce(locale, 'en'), coalesce(params, '{}'), to_user, to_phone, to_email);
$$;
revoke execute on function public.queue_notification(uuid, text, text, text, jsonb, uuid, text, text) from public, anon, authenticated;

-- Staff also see the people asking to join their business.
create or replace function public.can_see_profile(u uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select u = auth.uid()
    or public.is_platform_admin()
    or exists (select 1 from public.business_members m where m.user_id = u and public.is_business_staff(m.business_id))
    or exists (select 1 from public.business_customers c where c.user_id = u and public.is_business_staff(c.business_id))
    or exists (select 1 from public.join_requests r where r.user_id = u and r.status = 'pending' and public.is_business_staff(r.business_id));
$$;

create or replace function public.log_business_event(b uuid, ev text, note text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.business_events (business_id, event, actor_id, note) values (b, ev, auth.uid(), nullif(trim(note), ''));
$$;
revoke execute on function public.log_business_event(uuid, text, text) from public, anon, authenticated;

create or replace function public.active_profile()
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null then perform public.fail('auth.required', 'Sign in first.', '42501'); end if;
  if not exists (select 1 from public.profiles where id = auth.uid() and status = 'active') then
    perform public.fail('auth.disabled', 'This account is disabled.', '42501');
  end if;
  return auth.uid();
end $$;
revoke execute on function public.active_profile() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Registering a business
-- details: { name, legal_name, category, description, phone, email, address_line1,
--            address_line2, city, state, pincode, gstin, default_locale,
--            pan, registration_type, note_for_reviewer, bring_suppliers }
-- bring_suppliers = true connects the new business as a buyer of every business the person
-- already buys from. It can buy through them once Digitell approves it.
-- ---------------------------------------------------------------------------
create or replace function public.apply_for_business(details jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  me uuid := public.active_profile();
  b uuid;
  ph text := public.normalize_phone(details ->> 'phone');
begin
  if (select count(*) from public.businesses where owner_id = me and status in ('applied', 'needs_info')) >= 3 then
    perform public.fail('business.too_many_applications', 'You already have 3 applications waiting for review.', '22023');
  end if;
  if coalesce(length(trim(details ->> 'name')), 0) < 2 then
    perform public.fail('business.name_required', 'Enter the name customers know your business by.', '22023');
  end if;
  if nullif(trim(details ->> 'phone'), '') is not null and ph is null then
    perform public.fail('phone.invalid', 'Enter a valid mobile number.', '22023');
  end if;
  insert into public.businesses (name, legal_name, category, description, phone, email, address_line1, address_line2,
    city, state, pincode, gstin, default_locale, owner_id)
  values (trim(details ->> 'name'), nullif(trim(details ->> 'legal_name'), ''), nullif(trim(details ->> 'category'), ''),
    nullif(trim(details ->> 'description'), ''), ph, nullif(lower(trim(details ->> 'email')), ''),
    nullif(trim(details ->> 'address_line1'), ''), nullif(trim(details ->> 'address_line2'), ''),
    nullif(trim(details ->> 'city'), ''), nullif(trim(details ->> 'state'), ''), nullif(trim(details ->> 'pincode'), ''),
    nullif(upper(trim(details ->> 'gstin')), ''),
    case when details ->> 'default_locale' = 'hi' then 'hi' else 'en' end, me)
  returning id into b;
  insert into public.business_kyc (business_id, pan, registration_type, note_for_reviewer)
  values (b, nullif(upper(trim(details ->> 'pan')), ''), nullif(details ->> 'registration_type', ''),
    nullif(trim(details ->> 'note_for_reviewer'), ''));
  insert into public.business_members (business_id, user_id, roles, added_by) values (b, me, '{admin}', me);
  perform public.log_business_event(b, 'APPLIED');
  if coalesce((details ->> 'bring_suppliers')::boolean, false) then
    insert into public.business_buyers (seller_id, buyer_id, source, added_by, accepted_by)
    select c.business_id, b, 'link', me, me
    from public.business_customers c join public.businesses x on x.id = c.business_id
    where c.user_id = me and c.status = 'active' and x.status = 'active'
    on conflict do nothing;
  end if;
  return b;
exception
  when check_violation then
    perform public.fail('business.invalid_details', 'Check the GSTIN, PAN, PIN code and other details, then try again.', '22023');
    return null;
end $$;

-- After Digitell asked for more information, the owner sends the application back.
create or replace function public.resubmit_business(b uuid, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_business_role(b, 'admin') then
    perform public.fail('business.not_admin', 'Only the business''s owner or admins can do this.', '42501');
  end if;
  perform set_config('digitell.workflow', 'on', true);
  update public.businesses set status = 'applied', status_note = null, applied_at = now()
    where id = b and status = 'needs_info';
  perform set_config('digitell.workflow', 'off', true);
  if not found then perform public.fail('business.not_waiting', 'This application isn''t waiting for more information.', '22023'); end if;
  perform public.log_business_event(b, 'RESUBMITTED', note);
end $$;

-- Digitell's review. decision: approve, needs_info, reject, suspend, reinstate.
create or replace function public.review_business(b uuid, decision text, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.businesses;
  next_status public.business_status;
begin
  if not public.is_platform_admin() then
    perform public.fail('platform.not_admin', 'Only Digitell can review businesses.', '42501');
  end if;
  select * into x from public.businesses where id = b for update;
  if not found then perform public.fail('business.not_found', 'Business not found.', '22023'); end if;
  next_status := case
    when decision = 'approve' and x.status in ('applied', 'needs_info') then 'active'
    when decision = 'needs_info' and x.status = 'applied' then 'needs_info'
    when decision = 'reject' and x.status in ('applied', 'needs_info') then 'rejected'
    when decision = 'suspend' and x.status = 'active' then 'suspended'
    when decision = 'reinstate' and x.status = 'suspended' then 'active'
  end::public.business_status;
  if next_status is null then
    perform public.fail('business.bad_transition', 'That decision doesn''t apply to a business in this state.', '22023');
  end if;
  if decision in ('needs_info', 'reject', 'suspend') and coalesce(trim(note), '') = '' then
    perform public.fail('business.note_required', 'Tell the business why.', '22023');
  end if;
  perform set_config('digitell.workflow', 'on', true);
  update public.businesses set status = next_status,
    status_note = case when decision in ('approve', 'reinstate') then null else trim(note) end,
    approved_at = case when decision = 'approve' then now() else approved_at end
  where id = b;
  perform set_config('digitell.workflow', 'off', true);
  perform public.log_business_event(b, upper(decision), note);
  if x.owner_id is not null then
    perform public.queue_notification(b, 'push', 'business_' || decision, x.default_locale,
      jsonb_build_object('business_name', x.name, 'note', note), x.owner_id);
  end if;
end $$;

create or replace function public.close_business(b uuid, reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_business_owner(b) then
    perform public.fail('business.not_owner', 'Only the owner can close the business.', '42501');
  end if;
  if coalesce(trim(reason), '') = '' then perform public.fail('business.note_required', 'Tell us why you are closing.', '22023'); end if;
  perform set_config('digitell.workflow', 'on', true);
  update public.businesses set status = 'closed', status_note = trim(reason) where id = b and status <> 'closed';
  perform set_config('digitell.workflow', 'off', true);
  update public.invites set status = 'revoked', responded_at = now() where business_id = b and status = 'pending';
  update public.invite_links set revoked_at = now() where business_id = b and revoked_at is null;
  update public.join_requests set status = 'rejected', decided_at = now() where business_id = b and status = 'pending';
  perform public.log_business_event(b, 'CLOSED', reason);
end $$;

-- The owner hands the business to another active member of staff, who becomes owner.
create or replace function public.transfer_ownership(b uuid, new_owner uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_business_owner(b) then
    perform public.fail('business.not_owner', 'Only the owner can hand over the business.', '42501');
  end if;
  if not exists (select 1 from public.business_members m join public.profiles p on p.id = m.user_id
                 where m.business_id = b and m.user_id = new_owner and m.is_active and p.status = 'active') then
    perform public.fail('business.owner_not_staff', 'The new owner must be an active member of staff.', '22023');
  end if;
  perform set_config('digitell.workflow', 'on', true);
  update public.businesses set owner_id = new_owner where id = b;
  perform set_config('digitell.workflow', 'off', true);
  update public.business_members set roles = array(select distinct unnest(roles || '{admin}'::public.business_role[]))
    where business_id = b and user_id in (new_owner, auth.uid());
  perform public.log_business_event(b, 'OWNER_CHANGED', new_owner::text);
end $$;

-- Digitell gives an imported (unclaimed) business its owner.
create or replace function public.assign_business_owner(b uuid, new_owner uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_platform_admin() then
    perform public.fail('platform.not_admin', 'Only Digitell can do this.', '42501');
  end if;
  if not exists (select 1 from public.profiles where id = new_owner and status = 'active') then
    perform public.fail('business.owner_missing', 'That person has no active account.', '22023');
  end if;
  perform set_config('digitell.workflow', 'on', true);
  update public.businesses set owner_id = new_owner where id = b;
  perform set_config('digitell.workflow', 'off', true);
  insert into public.business_members (business_id, user_id, roles, added_by) values (b, new_owner, '{admin}', auth.uid())
  on conflict (business_id, user_id) do update
    set is_active = true, roles = array(select distinct unnest(public.business_members.roles || '{admin}'::public.business_role[]));
  perform public.log_business_event(b, 'OWNER_ASSIGNED', new_owner::text);
end $$;

-- Status and owner change only through the functions above.
create or replace function public.guard_business_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if current_setting('digitell.workflow', true) = 'on' then return new; end if;
  if new.status is distinct from old.status or new.owner_id is distinct from old.owner_id
     or new.plan is distinct from old.plan or new.max_staff is distinct from old.max_staff
     or new.max_customers is distinct from old.max_customers then
    perform public.fail('business.locked_field', 'That can''t be changed here.', '42501');
  end if;
  if new.status = 'active' and (new.legal_name is distinct from old.legal_name or new.gstin is distinct from old.gstin) then
    perform public.fail('business.legal_locked', 'Ask Digitell support to change the legal name or GSTIN of an approved business.', '42501');
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Invites
-- ---------------------------------------------------------------------------
-- Creates or refreshes a pending invite and queues its message. No permission checks:
-- callers check first.
create or replace function public.put_invite(
  b uuid, k public.invite_kind, ph text, em text, nm text, ctype public.customer_type,
  rl public.business_role[], nt text, loc text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  x public.businesses;
  inv uuid;
begin
  select * into x from public.businesses where id = b;
  -- Expired invites stop blocking a fresh one.
  update public.invites set status = 'expired'
    where business_id = b and kind = k and status = 'pending' and expires_at < now()
      and ((ph is not null and phone = ph) or (em is not null and email = em));
  select id into inv from public.invites
    where business_id = b and kind = k and status = 'pending'
      and ((ph is not null and phone = ph) or (em is not null and email = em))
    order by created_at limit 1 for update;
  if inv is not null then
    update public.invites set
      name = coalesce(nm, name), customer_type = coalesce(ctype, customer_type),
      roles = case when k = 'staff' then rl else roles end, note = coalesce(nt, note),
      phone = coalesce(phone, ph), email = coalesce(email, em),
      locale = coalesce(loc, locale), expires_at = now() + interval '14 days',
      last_sent_at = now(), send_count = send_count + 1, invited_by = auth.uid()
    where id = inv;
  else
    insert into public.invites (business_id, kind, phone, email, name, customer_type, roles, note, locale)
    values (b, k, ph, em, nm, ctype, coalesce(rl, '{}'), nt, coalesce(loc, x.default_locale))
    returning id into inv;
  end if;
  perform public.queue_notification(b,
    case when ph is not null then 'whatsapp' else 'email' end,
    k::text || '_invite', coalesce(loc, x.default_locale),
    jsonb_build_object('invite_id', inv, 'business_name', x.name, 'business_logo', x.logo_path,
      'invited_name', nm, 'inviter_name', (select full_name from public.profiles where id = auth.uid())),
    null, ph, em);
  return inv;
end $$;
revoke execute on function public.put_invite(uuid, public.invite_kind, text, text, text, public.customer_type,
  public.business_role[], text, text) from public, anon, authenticated;

create or replace function public.check_invite_quota(b uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.invites where business_id = b and last_sent_at > now() - interval '1 day') >= 500 then
    perform public.fail('invite.daily_limit', 'You have sent 500 invites today. Try again tomorrow.', '22023');
  end if;
end $$;
revoke execute on function public.check_invite_quota(uuid) from public, anon, authenticated;

-- Can this business take one more customer on its plan?
create or replace function public.check_customer_limit(b uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  lim int;
begin
  select max_customers into lim from public.businesses where id = b;
  if lim is not null and (select count(*) from public.business_customers where business_id = b and status = 'active')
       + (select count(*) from public.business_buyers where seller_id = b and status = 'active') >= lim then
    perform public.fail('plan.customer_limit', 'Your plan''s customer limit is reached. Upgrade to add more customers.', '22023');
  end if;
end $$;
revoke execute on function public.check_customer_limit(uuid) from public, anon, authenticated;

create or replace function public.check_staff_limit(b uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  lim int;
begin
  select max_staff into lim from public.businesses where id = b;
  if lim is not null and (select count(*) from public.business_members where business_id = b and is_active) >= lim then
    perform public.fail('plan.staff_limit', 'Your plan''s staff limit is reached. Upgrade to add more staff.', '22023');
  end if;
end $$;
revoke execute on function public.check_staff_limit(uuid) from public, anon, authenticated;

-- Invite one customer by phone (or email). Sending again to the same number resends the
-- invite. The answer never reveals whether the number already uses Digitell.
create or replace function public.invite_customer(
  b uuid, phone text, name text default null, customer_type public.customer_type default null,
  note text default null, email text default null, locale text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  ph text := public.normalize_phone(phone);
  em text := nullif(lower(trim(email)), '');
begin
  if not (public.has_business_role(b, 'order_manager') or public.has_business_role(b, 'support_agent')) then
    perform public.fail('invite.not_allowed', 'Only owners, admins, order managers and support staff can invite customers.', '42501');
  end if;
  if not exists (select 1 from public.businesses where id = b and status = 'active') then
    perform public.fail('business.not_active', 'Your business can invite customers once Digitell approves it.', '22023');
  end if;
  if ph is null and nullif(trim(phone), '') is not null then
    perform public.fail('phone.invalid', 'Enter a valid mobile number.', '22023');
  end if;
  if ph is null and em is null then
    perform public.fail('invite.contact_required', 'Enter the customer''s mobile number.', '22023');
  end if;
  if locale is not null and locale not in ('en', 'hi') then
    perform public.fail('invite.bad_locale', 'Choose English or Hindi.', '22023');
  end if;
  -- The business already knows its own customers, so this tells it nothing new.
  if exists (select 1 from public.business_customers c join public.profiles p on p.id = c.user_id
             where c.business_id = b and c.status = 'active' and (p.phone = ph or lower(p.email) = em)) then
    perform public.fail('invite.already_customer', 'This person is already your customer.', '22023');
  end if;
  perform public.check_invite_quota(b);
  perform public.check_customer_limit(b);
  return public.put_invite(b, 'customer', ph, em, nullif(trim(name), ''), customer_type, '{}', nullif(trim(note), ''), locale);
end $$;

-- Bulk import from a CSV the app has parsed: rows = [{phone, name, customer_type, note, email}].
-- Returns {invited, already_customers, failed: [{row, code, message}]}. Up to 500 rows a call.
create or replace function public.bulk_invite_customers(b uuid, rows jsonb, locale text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r jsonb;
  i int := 0;
  invited int := 0;
  already int := 0;
  failed jsonb := '[]';
  ctype public.customer_type;
  code text;
  msg text;
begin
  if jsonb_typeof(rows) <> 'array' then perform public.fail('import.bad_rows', 'Nothing to import.', '22023'); end if;
  if jsonb_array_length(rows) > 500 then
    perform public.fail('import.too_many', 'Import up to 500 customers at a time.', '22023');
  end if;
  for r in select * from jsonb_array_elements(rows) loop
    i := i + 1;
    begin
      ctype := case when r ->> 'customer_type' in ('individual', 'business', 'government', 'institution', 'contractor')
                    then (r ->> 'customer_type')::public.customer_type end;
      perform public.invite_customer(b, r ->> 'phone', r ->> 'name', ctype, r ->> 'note', r ->> 'email', locale);
      invited := invited + 1;
    exception when others then
      get stacked diagnostics code = pg_exception_hint, msg = message_text;
      if code = 'invite.already_customer' then
        already := already + 1;
      elsif code in ('invite.not_allowed', 'business.not_active', 'invite.daily_limit', 'plan.customer_limit') then
        raise;  -- stops the whole import; nothing after this row would work either
      else
        failed := failed || jsonb_build_object('row', i, 'code', nullif(code, ''), 'message', msg);
      end if;
    end;
  end loop;
  return jsonb_build_object('invited', invited, 'already_customers', already, 'failed', failed);
end $$;

-- Invite someone to work at the business. Possible while the application is in review.
create or replace function public.invite_staff(
  b uuid, phone text, roles public.business_role[], name text default null, email text default null, locale text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  ph text := public.normalize_phone(phone);
  em text := nullif(lower(trim(email)), '');
begin
  if not public.has_business_role(b, 'admin') then
    perform public.fail('invite.not_allowed', 'Only the owner and admins can invite staff.', '42501');
  end if;
  if cardinality(coalesce(roles, '{}')) = 0 then
    perform public.fail('invite.roles_required', 'Choose at least one role.', '22023');
  end if;
  if ph is null and nullif(trim(phone), '') is not null then
    perform public.fail('phone.invalid', 'Enter a valid mobile number.', '22023');
  end if;
  if ph is null and em is null then
    perform public.fail('invite.contact_required', 'Enter their mobile number.', '22023');
  end if;
  if exists (select 1 from public.business_members m join public.profiles p on p.id = m.user_id
             where m.business_id = b and m.is_active and (p.phone = ph or lower(p.email) = em)) then
    perform public.fail('invite.already_staff', 'This person already works here. Change their roles instead.', '22023');
  end if;
  perform public.check_invite_quota(b);
  perform public.check_staff_limit(b);
  return public.put_invite(b, 'staff', ph, em, nullif(trim(name), ''), null, roles, null, locale);
end $$;

create or replace function public.revoke_invite(inv uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.invites;
begin
  select * into x from public.invites where id = inv for update;
  if not found or not (
    (x.kind = 'customer' and (public.has_business_role(x.business_id, 'order_manager') or public.has_business_role(x.business_id, 'support_agent')))
    or (x.kind = 'staff' and public.has_business_role(x.business_id, 'admin'))) then
    perform public.fail('invite.not_allowed', 'You can''t change this invite.', '42501');
  end if;
  if x.status <> 'pending' then perform public.fail('invite.not_pending', 'This invite has already been answered.', '22023'); end if;
  update public.invites set status = 'revoked', responded_at = now() where id = inv;
end $$;

-- Is this invite addressed to the caller's verified phone or email?
create or replace function public.invite_is_mine(x public.invites)
returns boolean language sql stable security definer set search_path = '' as $$
  select (x.phone is not null and x.phone = public.my_verified_phone())
      or (x.email is not null and x.email = public.my_verified_email());
$$;
revoke execute on function public.invite_is_mine(public.invites) from public, anon, authenticated;

-- Makes the caller a customer of the business (or turns a left/blocked link back on).
create or replace function public.link_customer(b uuid, u uuid, src text, ctype public.customer_type, nm text, by_user uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.business_customers (business_id, user_id, customer_type, display_name, source, added_by)
  values (b, u, coalesce(ctype, 'individual'), nm, src, by_user)
  on conflict (business_id, user_id) do update
    set status = 'active', status_changed_at = now(),
        customer_type = coalesce(ctype, public.business_customers.customer_type),
        display_name = coalesce(public.business_customers.display_name, excluded.display_name)
  where public.business_customers.status <> 'active';
end $$;
revoke execute on function public.link_customer(uuid, uuid, text, public.customer_type, text, uuid) from public, anon, authenticated;

-- Makes business buyer a customer of seller b (or turns a left/blocked link back on).
create or replace function public.link_buyer(b uuid, buyer uuid, src text, nm text, by_user uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.business_buyers (seller_id, buyer_id, display_name, source, added_by, accepted_by)
  values (b, buyer, nm, src, by_user, auth.uid())
  on conflict (seller_id, buyer_id) do update
    set status = 'active', status_changed_at = now(), accepted_by = auth.uid()
  where public.business_buyers.status <> 'active';
end $$;
revoke execute on function public.link_buyer(uuid, uuid, text, text, uuid) from public, anon, authenticated;

-- Check that the caller may sign their business up as a buyer of seller b.
create or replace function public.check_can_buy_as(b uuid, buyer uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if buyer = b then perform public.fail('buyer.same_business', 'A business can''t buy from itself.', '22023'); end if;
  if not public.has_business_role(buyer, 'admin') then
    perform public.fail('buyer.not_admin', 'Only the owner or an admin can connect their business as a buyer.', '42501');
  end if;
end $$;
revoke execute on function public.check_can_buy_as(uuid, uuid) from public, anon, authenticated;

-- The person answers an invite sent to their verified phone or email. A customer invite can
-- be accepted for one of the caller's businesses (as_business) instead of for themselves.
create or replace function public.accept_invite(inv uuid, as_business uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me uuid := public.active_profile();
  x public.invites;
  st public.business_status;
begin
  select * into x from public.invites where id = inv for update;
  if not found or not public.invite_is_mine(x) then
    perform public.fail('invite.not_found', 'This invite isn''t for your number. Sign in with the number it was sent to.', '42501');
  end if;
  if x.status <> 'pending' then perform public.fail('invite.not_pending', 'This invite has already been used or cancelled.', '22023'); end if;
  if x.expires_at < now() then
    update public.invites set status = 'expired' where id = inv;
    return jsonb_build_object('status', 'expired', 'business_id', x.business_id);
  end if;
  select status into st from public.businesses where id = x.business_id;
  if x.kind = 'customer' then
    if st <> 'active' then perform public.fail('business.not_active', 'This business isn''t taking customers right now.', '22023'); end if;
    perform public.check_customer_limit(x.business_id);
    if as_business is not null then
      perform public.check_can_buy_as(x.business_id, as_business);
      perform public.link_buyer(x.business_id, as_business, 'invite', x.name, x.invited_by);
    else
      perform public.link_customer(x.business_id, me, 'invite', x.customer_type, x.name, x.invited_by);
    end if;
  else
    if as_business is not null then
      perform public.fail('invite.staff_in_person', 'A staff invite is accepted in person.', '22023');
    end if;
    if st in ('rejected', 'closed', 'suspended') then
      perform public.fail('business.not_active', 'This business isn''t open right now.', '22023');
    end if;
    perform public.check_staff_limit(x.business_id);
    insert into public.business_members (business_id, user_id, roles, added_by) values (x.business_id, me, x.roles, x.invited_by)
    on conflict (business_id, user_id) do update set is_active = true,
      roles = array(select distinct unnest(public.business_members.roles || excluded.roles));
  end if;
  -- Any other pending invite from this business to the same person is now settled too.
  update public.invites set status = 'accepted', responded_at = now(), accepted_by = me
    where business_id = x.business_id and kind = x.kind and status = 'pending' and public.invite_is_mine(invites);
  return jsonb_build_object('status', 'accepted', 'business_id', x.business_id, 'kind', x.kind, 'as_business', as_business);
end $$;

create or replace function public.decline_invite(inv uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.invites;
begin
  perform public.active_profile();
  select * into x from public.invites where id = inv for update;
  if not found or not public.invite_is_mine(x) then
    perform public.fail('invite.not_found', 'Invite not found.', '42501');
  end if;
  if x.status <> 'pending' then perform public.fail('invite.not_pending', 'This invite has already been answered.', '22023'); end if;
  update public.invites set status = 'declined', responded_at = now() where id = inv;
end $$;

-- ---------------------------------------------------------------------------
-- Invite links and QR codes
-- ---------------------------------------------------------------------------
-- 8 characters without look-alikes (no 0/O, 1/I/L), easy to read out over the phone.
create or replace function public.new_invite_code()
returns text language plpgsql volatile set search_path = '' as $$
declare
  alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  raw bytea := uuid_send(gen_random_uuid());
  code text := '';
begin
  for i in 0..7 loop
    code := code || substr(alphabet, 1 + (get_byte(raw, i) % length(alphabet)), 1);
  end loop;
  return code;
end $$;
revoke execute on function public.new_invite_code() from public, anon, authenticated;

create or replace function public.create_invite_link(
  b uuid, label text default null, requires_approval boolean default true,
  max_uses int default null, valid_days int default 90)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c text;
  l uuid;
begin
  if not (public.has_business_role(b, 'order_manager') or public.has_business_role(b, 'support_agent')) then
    perform public.fail('invite.not_allowed', 'Only owners, admins, order managers and support staff can share invite links.', '42501');
  end if;
  if not exists (select 1 from public.businesses where id = b and status = 'active') then
    perform public.fail('business.not_active', 'Your business can invite customers once Digitell approves it.', '22023');
  end if;
  -- An open link (no approval) must be limited, so a forwarded link can't open the catalogue to everyone.
  if not requires_approval and (max_uses is null or max_uses > 200 or valid_days is null or valid_days > 30) then
    perform public.fail('invite.open_link_limits', 'A link without approval needs at most 200 uses and 30 days.', '22023');
  end if;
  loop
    c := public.new_invite_code();
    exit when not exists (select 1 from public.invite_links where code = c);
  end loop;
  insert into public.invite_links (business_id, code, label, requires_approval, max_uses, expires_at)
  values (b, c, nullif(trim(label), ''), requires_approval, max_uses,
    case when valid_days is not null then now() + make_interval(days => valid_days) end)
  returning id into l;
  return jsonb_build_object('id', l, 'code', c);
end $$;

create or replace function public.revoke_invite_link(l uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  b uuid;
begin
  select business_id into b from public.invite_links where id = l;
  if b is null or not (public.has_business_role(b, 'order_manager') or public.has_business_role(b, 'support_agent')) then
    perform public.fail('invite.not_allowed', 'You can''t change this link.', '42501');
  end if;
  update public.invite_links set revoked_at = coalesce(revoked_at, now()) where id = l;
end $$;

create or replace function public.usable_link(c text)
returns public.invite_links language sql stable security definer set search_path = '' as $$
  select l.* from public.invite_links l join public.businesses x on x.id = l.business_id
  where l.code = upper(trim(c)) and l.revoked_at is null and (l.expires_at is null or l.expires_at > now())
    and (l.max_uses is null or l.use_count < l.max_uses) and x.status = 'active';
$$;
revoke execute on function public.usable_link(text) from public, anon, authenticated;

-- What the person sees before joining: the business's name and logo, nothing more.
create or replace function public.preview_invite_code(code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  l public.invite_links := public.usable_link(code);
begin
  perform public.active_profile();
  if l.id is null then perform public.fail('invite.code_invalid', 'This code isn''t valid any more. Ask the business for a new one.', '22023'); end if;
  return (select jsonb_build_object('business_id', x.id, 'name', x.name, 'logo_path', x.logo_path,
      'brand_color', x.brand_color, 'city', x.city, 'requires_approval', l.requires_approval,
      'already_customer', exists (select 1 from public.business_customers c
                                  where c.business_id = x.id and c.user_id = auth.uid() and c.status = 'active'))
    from public.businesses x where x.id = l.business_id);
end $$;

-- Use a code, for yourself or for one of your businesses (as_business).
-- Returns {status: joined | requested | already_customer, business_id}.
create or replace function public.join_with_code(code text, message text default null, as_business uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me uuid := public.active_profile();
  l public.invite_links := public.usable_link(code);
  link_status public.customer_link_status;
begin
  if l.id is null then perform public.fail('invite.code_invalid', 'This code isn''t valid any more. Ask the business for a new one.', '22023'); end if;
  if as_business is not null then
    perform public.check_can_buy_as(l.business_id, as_business);
    select status into link_status from public.business_buyers where seller_id = l.business_id and buyer_id = as_business;
  else
    select status into link_status from public.business_customers where business_id = l.business_id and user_id = me;
  end if;
  if link_status = 'active' then
    return jsonb_build_object('status', 'already_customer', 'business_id', l.business_id);
  end if;
  update public.invite_links set use_count = use_count + 1 where id = l.id;
  -- Someone the business blocked always needs a person to let them back in.
  if l.requires_approval or link_status = 'blocked' then
    insert into public.join_requests (business_id, link_id, user_id, buyer_business_id, message)
    values (l.business_id, l.id, me, as_business, nullif(left(trim(message), 500), ''))
    on conflict (business_id, user_id) where status = 'pending'
    do update set buyer_business_id = excluded.buyer_business_id, message = excluded.message;
    return jsonb_build_object('status', 'requested', 'business_id', l.business_id);
  end if;
  perform public.check_customer_limit(l.business_id);
  if as_business is not null then
    perform public.link_buyer(l.business_id, as_business, 'link', null, l.created_by);
  else
    perform public.link_customer(l.business_id, me, 'link', null, null, l.created_by);
  end if;
  return jsonb_build_object('status', 'joined', 'business_id', l.business_id);
end $$;

create or replace function public.review_join_request(r uuid, approve boolean, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  x public.join_requests;
begin
  select * into x from public.join_requests where id = r for update;
  if not found or not (public.has_business_role(x.business_id, 'order_manager') or public.has_business_role(x.business_id, 'support_agent')) then
    perform public.fail('invite.not_allowed', 'You can''t answer this request.', '42501');
  end if;
  if x.status <> 'pending' then perform public.fail('join.not_pending', 'This request has already been answered.', '22023'); end if;
  if approve then
    perform public.check_customer_limit(x.business_id);
    if x.buyer_business_id is not null then
      insert into public.business_buyers (seller_id, buyer_id, source, added_by, accepted_by)
      values (x.business_id, x.buyer_business_id, 'link', auth.uid(), x.user_id)
      on conflict (seller_id, buyer_id) do update set status = 'active', status_changed_at = now()
      where public.business_buyers.status <> 'active';
    else
      perform public.link_customer(x.business_id, x.user_id, 'link', null, null, auth.uid());
    end if;
  end if;
  update public.join_requests set status = case when approve then 'approved' else 'rejected' end::public.join_request_status,
    decided_by = auth.uid(), decided_at = now() where id = r;
  perform public.queue_notification(x.business_id, 'push', case when approve then 'join_approved' else 'join_rejected' end,
    (select locale from public.profiles where id = x.user_id),
    jsonb_build_object('business_name', (select name from public.businesses where id = x.business_id), 'note', note), x.user_id);
end $$;

-- ---------------------------------------------------------------------------
-- Leaving, blocking, staff roles
-- ---------------------------------------------------------------------------
-- Stop buying from a business, in person or (as_business) for one of your businesses.
create or replace function public.leave_business(b uuid, as_business uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me uuid := public.active_profile();
begin
  if as_business is not null then
    if not public.is_business_admin(as_business) then
      perform public.fail('buyer.not_admin', 'Only the owner or an admin can do this.', '42501');
    end if;
    update public.business_buyers set status = 'left', status_changed_at = now()
      where seller_id = b and buyer_id = as_business and status = 'active';
    if not found then perform public.fail('customer.not_linked', 'Your business doesn''t buy from this business.', '22023'); end if;
    return;
  end if;
  update public.business_customers set status = 'left', status_changed_at = now()
    where business_id = b and user_id = me and status = 'active';
  if not found then perform public.fail('customer.not_linked', 'You are not a customer of this business.', '22023'); end if;
  update public.join_requests set status = 'cancelled', decided_at = now() where business_id = b and user_id = me and status = 'pending';
end $$;

-- Staff block or unblock a customer. A customer who left can only come back by invite.
create or replace function public.set_customer_status(b uuid, customer uuid, new_status public.customer_link_status, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  cur public.customer_link_status;
begin
  if not (public.has_business_role(b, 'order_manager') or public.has_business_role(b, 'support_agent')) then
    perform public.fail('customer.not_allowed', 'Only owners, admins, order managers and support staff can do this.', '42501');
  end if;
  select status into cur from public.business_customers where business_id = b and user_id = customer for update;
  if cur is null then perform public.fail('customer.not_linked', 'That person is not your customer.', '22023'); end if;
  if not ((cur = 'active' and new_status = 'blocked') or (cur = 'blocked' and new_status = 'active')) then
    perform public.fail('customer.bad_transition', 'A customer who left can only come back through a new invite.', '22023');
  end if;
  update public.business_customers set status = new_status, status_changed_at = now(),
    notes = case when nullif(trim(note), '') is null then notes
                 else concat_ws(E'\n', notes, to_char(now() at time zone 'Asia/Kolkata', 'DD Mon YYYY') || ': ' || trim(note)) end
  where business_id = b and user_id = customer;
end $$;

-- Staff block or unblock a buying business, like set_customer_status.
create or replace function public.set_buyer_status(b uuid, buyer uuid, new_status public.customer_link_status, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  cur public.customer_link_status;
begin
  if not (public.has_business_role(b, 'order_manager') or public.has_business_role(b, 'support_agent')) then
    perform public.fail('customer.not_allowed', 'Only owners, admins, order managers and support staff can do this.', '42501');
  end if;
  select status into cur from public.business_buyers where seller_id = b and buyer_id = buyer for update;
  if cur is null then perform public.fail('customer.not_linked', 'That business doesn''t buy from you.', '22023'); end if;
  if not ((cur = 'active' and new_status = 'blocked') or (cur = 'blocked' and new_status = 'active')) then
    perform public.fail('customer.bad_transition', 'A business that left can only come back through a new invite.', '22023');
  end if;
  update public.business_buyers set status = new_status, status_changed_at = now(),
    notes = case when nullif(trim(note), '') is null then notes
                 else concat_ws(E'\n', notes, to_char(now() at time zone 'Asia/Kolkata', 'DD Mon YYYY') || ': ' || trim(note)) end
  where seller_id = b and buyer_id = buyer;
end $$;

-- A customer who now has a business of their own starts buying for it from a supplier they
-- already use. Their personal link and past orders stay as they are. The supplier was chosen
-- by the business once already, so no new invite is needed, and the supplier sees the
-- business's name only because the customer chose to connect it.
create or replace function public.buy_as_business(seller uuid, buyer uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.check_can_buy_as(seller, buyer);
  if not public.is_person_customer(seller) then
    perform public.fail('buyer.not_customer', 'You can only bring along businesses you already buy from.', '42501');
  end if;
  if exists (select 1 from public.business_buyers where seller_id = seller and buyer_id = buyer and status = 'blocked') then
    perform public.fail('buyer.blocked', 'This supplier has stopped selling to your business. Ask them for an invite.', '42501');
  end if;
  perform public.check_customer_limit(seller);
  perform public.link_buyer(seller, buyer, 'link', null, auth.uid());
end $$;

create or replace function public.set_member_roles(b uuid, member uuid, roles public.business_role[], title text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_business_role(b, 'admin') then
    perform public.fail('staff.not_allowed', 'Only the owner and admins can change staff roles.', '42501');
  end if;
  if cardinality(coalesce(roles, '{}')) = 0 then
    perform public.fail('staff.roles_required', 'Choose at least one role, or remove the person instead.', '22023');
  end if;
  if exists (select 1 from public.businesses where id = b and owner_id = member) and not ('admin' = any (roles)) then
    perform public.fail('staff.owner_is_admin', 'The owner always keeps every permission.', '22023');
  end if;
  update public.business_members set roles = set_member_roles.roles, title = coalesce(nullif(trim(set_member_roles.title), ''), business_members.title)
    where business_id = b and user_id = member and is_active;
  if not found then perform public.fail('staff.not_member', 'That person doesn''t work here.', '22023'); end if;
end $$;

-- Remove someone from staff (or leave, when member is yourself). The owner can't be removed.
create or replace function public.remove_member(b uuid, member uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not (public.has_business_role(b, 'admin') or (member = auth.uid() and public.is_business_staff(b))) then
    perform public.fail('staff.not_allowed', 'Only the owner and admins can remove staff.', '42501');
  end if;
  if exists (select 1 from public.businesses where id = b and owner_id = member) then
    perform public.fail('staff.owner_cannot_leave', 'Hand the business to someone else before the owner leaves.', '22023');
  end if;
  update public.business_members set is_active = false where business_id = b and user_id = member and is_active;
  if not found then perform public.fail('staff.not_member', 'That person doesn''t work here.', '22023'); end if;
end $$;

-- ---------------------------------------------------------------------------
-- Reads for the app
-- ---------------------------------------------------------------------------
-- Everything the app needs at start-up, in one small response.
create or replace function public.my_context()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null then perform public.fail('auth.required', 'Sign in first.', '42501'); end if;
  return jsonb_strip_nulls(jsonb_build_object(
    'user', (select jsonb_build_object('id', p.id, 'full_name', p.full_name, 'phone', p.phone, 'email', p.email,
               'locale', p.locale, 'status', p.status) from public.profiles p where p.id = me),
    'platform_admin', public.is_platform_admin(),
    'staff_of', coalesce((
      select jsonb_agg(jsonb_build_object('business_id', x.id, 'name', x.name, 'logo_path', x.logo_path,
        'brand_color', x.brand_color, 'status', x.status, 'status_note', x.status_note,
        'is_owner', x.owner_id = me, 'roles', m.roles,
        'unread_chats', (select count(*) from public.conversations cv
                         where cv.business_id = x.id and cv.last_message_at is not null and cv.last_sender_id is distinct from me
                           and cv.last_message_at > coalesce((select r.last_read_at from public.conversation_reads r
                                                             where r.conversation_id = cv.id and r.user_id = me), '-infinity')),
        'pending_join_requests', (select count(*) from public.join_requests j where j.business_id = x.id and j.status = 'pending'))
        order by x.name)
      from public.business_members m join public.businesses x on x.id = m.business_id
      where m.user_id = me and m.is_active), '[]'),
    'customer_of', coalesce((
      select jsonb_agg(jsonb_build_object('business_id', x.id, 'name', x.name, 'logo_path', x.logo_path,
        'brand_color', x.brand_color, 'default_locale', x.default_locale, 'business_status', x.status,
        'link_status', c.status,
        'unread_chats', (select count(*) from public.conversations cv
                         where cv.business_id = x.id and cv.customer_id = me and cv.last_message_at is not null
                           and cv.last_sender_id is distinct from me
                           and cv.last_message_at > coalesce((select r.last_read_at from public.conversation_reads r
                                                             where r.conversation_id = cv.id and r.user_id = me), '-infinity')))
        order by c.status, x.name)
      from public.business_customers c join public.businesses x on x.id = c.business_id
      where c.user_id = me), '[]'),
    -- Suppliers each of the caller's businesses buys from (when they may buy for it).
    'buying_for', coalesce((
      select jsonb_agg(jsonb_build_object('business_id', x.id, 'name', x.name, 'logo_path', x.logo_path,
        'brand_color', x.brand_color, 'business_status', x.status, 'link_status', bb.status,
        'as_business_id', y.id, 'as_business_name', y.name) order by y.name, x.name)
      from public.business_buyers bb
      join public.businesses x on x.id = bb.seller_id
      join public.businesses y on y.id = bb.buyer_id
      where public.is_purchaser_of(bb.buyer_id)), '[]'),
    'invites', coalesce((
      select jsonb_agg(jsonb_build_object('id', i.id, 'kind', i.kind, 'roles', case when i.kind = 'staff' then i.roles end,
        'expires_at', i.expires_at, 'business_id', x.id, 'business_name', x.name, 'logo_path', x.logo_path,
        'brand_color', x.brand_color, 'invited_by_name', (select full_name from public.profiles where id = i.invited_by))
        order by i.created_at desc)
      from public.invites i join public.businesses x on x.id = i.business_id
      where i.status = 'pending' and i.expires_at > now() and public.invite_is_mine(i)
        and (i.kind = 'staff' or x.status = 'active')), '[]'),
    'join_requests', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'business_id', x.id, 'business_name', x.name, 'created_at', j.created_at))
      from public.join_requests j join public.businesses x on x.id = j.business_id
      where j.user_id = me and j.status = 'pending'), '[]')
  ));
end $$;

-- Catalogue changes since the last sync, in one language. Pass since = null for everything.
-- Returns {server_time, locale, categories, products, removed_product_ids, removed_category_ids}.
-- Keep server_time and send it back as since next time.
create or replace function public.catalog_sync(b uuid, since timestamptz default null, locale text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  staff boolean := public.is_business_staff(b);
  loc text;
  t timestamptz := now();
begin
  if not (staff or public.is_business_customer(b)) then
    perform public.fail('catalog.not_allowed', 'You can only see catalogues of businesses you are connected to.', '42501');
  end if;
  loc := coalesce(case when locale in ('en', 'hi') then locale end,
                  (select p.locale from public.profiles p where p.id = auth.uid()),
                  (select x.default_locale from public.businesses x where x.id = b));
  return jsonb_build_object(
    'server_time', t,
    'locale', loc,
    'categories', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', c.id, 'slug', c.slug,
        'name', coalesce(c.translations -> loc ->> 'name', c.name), 'sort_order', c.sort_order, 'is_active', c.is_active))
        order by c.sort_order, c.name)
      from public.categories c
      where c.business_id = b and (since is null or c.updated_at > since) and (staff or c.is_active)), '[]'),
    'products', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', p.id, 'sku', p.sku, 'category_id', p.category_id,
        'name', coalesce(p.translations -> loc ->> 'name', p.name),
        'description', coalesce(p.translations -> loc ->> 'description', p.description),
        'key_features', case when jsonb_typeof(p.translations -> loc -> 'key_features') = 'array'
                             then p.translations -> loc -> 'key_features' else to_jsonb(p.key_features) end,
        'listed_price', case when p.pricing_type = 'quote' then null else p.listed_price end,
        'pricing_type', p.pricing_type, 'tax_rate', p.tax_rate, 'tax_note', p.tax_note, 'unit', p.unit,
        'status', p.status, 'specifications', nullif(p.specifications, '{}'::jsonb),
        'images', (select jsonb_agg(i.storage_path order by i.sort_order) from public.product_images i where i.product_id = p.id),
        'updated_at', p.updated_at)) order by p.name)
      from public.products p
      where p.business_id = b and (since is null or p.updated_at > since)
        and (staff or p.status in ('published', 'temporarily_unavailable'))), '[]'),
    'removed_product_ids', case when since is null or staff then '[]'::jsonb else coalesce((
      select jsonb_agg(p.id) from public.products p
      where p.business_id = b and p.updated_at > since and p.status not in ('published', 'temporarily_unavailable')), '[]') end,
    'removed_category_ids', case when since is null or staff then '[]'::jsonb else coalesce((
      select jsonb_agg(c.id) from public.categories c
      where c.business_id = b and c.updated_at > since and not c.is_active), '[]') end
  );
end $$;

-- A page of the business's customers for staff, newest first or matching a search.
create or replace function public.list_customers(
  b uuid, search text default null, only_status public.customer_link_status default 'active',
  page_size int default 30, joined_before timestamptz default null)
returns table (user_id uuid, name text, phone text, email text, customer_type public.customer_type,
  status public.customer_link_status, tags text[], joined_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_business_staff(b) then
    perform public.fail('customer.not_allowed', 'Only staff can see the customer list.', '42501');
  end if;
  return query
    select c.user_id, coalesce(nullif(c.display_name, ''), p.full_name), p.phone, p.email, c.customer_type,
      c.status, c.tags, c.joined_at
    from public.business_customers c join public.profiles p on p.id = c.user_id
    where c.business_id = b
      and (only_status is null or c.status = only_status)
      and (joined_before is null or c.joined_at < joined_before)
      and (nullif(trim(search), '') is null
           or coalesce(c.display_name, '') ilike '%' || trim(search) || '%'
           or coalesce(p.full_name, '') ilike '%' || trim(search) || '%'
           or (length(regexp_replace(search, '[^0-9]', '', 'g')) >= 4
               and coalesce(p.phone, '') like '%' || regexp_replace(search, '[^0-9]', '', 'g') || '%'))
    order by c.joined_at desc
    limit least(greatest(coalesce(page_size, 30), 1), 100);
end $$;

-- ---------------------------------------------------------------------------
-- Access rules and rights
-- ---------------------------------------------------------------------------
alter table public.invites enable row level security;
alter table public.invite_links enable row level security;
alter table public.join_requests enable row level security;
alter table public.notification_outbox enable row level security;

-- Staff see their business's invites, links and requests. Invitees see theirs through my_context().
create policy invites_select on public.invites for select to authenticated using (public.is_business_staff(business_id));
create policy invite_links_select on public.invite_links for select to authenticated using (public.is_business_staff(business_id));
create policy join_requests_select on public.join_requests for select to authenticated
  using (user_id = auth.uid() or public.is_business_staff(business_id));
-- notification_outbox: no policies and no grants. Only the server-side sender reads it.

grant select on public.invites, public.invite_links, public.join_requests to authenticated;

revoke execute on function
  public.apply_for_business(jsonb), public.resubmit_business(uuid, text), public.review_business(uuid, text, text),
  public.close_business(uuid, text), public.transfer_ownership(uuid, uuid), public.assign_business_owner(uuid, uuid),
  public.invite_customer(uuid, text, text, public.customer_type, text, text, text),
  public.bulk_invite_customers(uuid, jsonb, text),
  public.invite_staff(uuid, text, public.business_role[], text, text, text), public.revoke_invite(uuid),
  public.accept_invite(uuid, uuid), public.decline_invite(uuid),
  public.create_invite_link(uuid, text, boolean, int, int), public.revoke_invite_link(uuid),
  public.preview_invite_code(text), public.join_with_code(text, text, uuid), public.review_join_request(uuid, boolean, text),
  public.leave_business(uuid, uuid), public.set_customer_status(uuid, uuid, public.customer_link_status, text),
  public.set_buyer_status(uuid, uuid, public.customer_link_status, text), public.buy_as_business(uuid, uuid),
  public.set_member_roles(uuid, uuid, public.business_role[], text), public.remove_member(uuid, uuid),
  public.my_context(), public.catalog_sync(uuid, timestamptz, text),
  public.list_customers(uuid, text, public.customer_link_status, int, timestamptz)
  from public, anon;
grant execute on function
  public.apply_for_business(jsonb), public.resubmit_business(uuid, text), public.review_business(uuid, text, text),
  public.close_business(uuid, text), public.transfer_ownership(uuid, uuid), public.assign_business_owner(uuid, uuid),
  public.invite_customer(uuid, text, text, public.customer_type, text, text, text),
  public.bulk_invite_customers(uuid, jsonb, text),
  public.invite_staff(uuid, text, public.business_role[], text, text, text), public.revoke_invite(uuid),
  public.accept_invite(uuid, uuid), public.decline_invite(uuid),
  public.create_invite_link(uuid, text, boolean, int, int), public.revoke_invite_link(uuid),
  public.preview_invite_code(text), public.join_with_code(text, text, uuid), public.review_join_request(uuid, boolean, text),
  public.leave_business(uuid, uuid), public.set_customer_status(uuid, uuid, public.customer_link_status, text),
  public.set_buyer_status(uuid, uuid, public.customer_link_status, text), public.buy_as_business(uuid, uuid),
  public.set_member_roles(uuid, uuid, public.business_role[], text), public.remove_member(uuid, uuid),
  public.my_context(), public.catalog_sync(uuid, timestamptz, text),
  public.list_customers(uuid, text, public.customer_link_status, int, timestamptz)
  to authenticated;
