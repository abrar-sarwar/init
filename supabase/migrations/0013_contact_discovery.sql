-- 0013_contact_discovery.sql
-- Finding friends from contacts. Additive; not applied to any hosted database.
--
-- Privacy design (why not just hashes): phone numbers have so few possibilities that a hash of
-- one is trivially reversed, so hashing on the device protects nothing. Instead:
--
-- * Only people who opted in can be found, and only by an identifier the account has VERIFIED
--   (auth.users.email with email_confirmed_at, auth.users.phone with phone_confirmed_at). Both
--   switches are off by default.
-- * The app sends the contacts the person chose, normalized, in one authenticated TLS request.
--   match_contacts() compares them in memory and returns only the position of each match in the
--   list and that account's public profile. It never returns an email or phone number, and it
--   stores nothing it was sent: no table here holds an address book, a contact, or a hash of one.
-- * Each account may ask a few times a day, for a bounded number of contacts each time, so the
--   function can't be used to test the whole phone-number space. Only the count is kept.
-- * Blocked people are never found, in either direction. The caller is never matched to themselves.
--
-- Contact information is used for nothing else: not recommendations, sponsors or ads.

create table public.discovery_settings (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  by_email boolean not null default false,
  by_phone boolean not null default false,
  updated_at timestamptz not null default now()
);

create table public.contact_match_usage (
  user_id uuid not null references public.profiles (id) on delete cascade,
  day date not null,
  requests integer not null default 0,
  primary key (user_id, day)
);

alter table public.discovery_settings enable row level security;
alter table public.contact_match_usage enable row level security;
revoke all on table public.discovery_settings from public, anon, authenticated;
revoke all on table public.contact_match_usage from public, anon, authenticated;
grant select on table public.discovery_settings to authenticated;
grant select on table public.contact_match_usage to authenticated;
create policy "discovery settings: own row"
  on public.discovery_settings for select to authenticated using (user_id = (select auth.uid()));
create policy "contact match usage: own rows"
  on public.contact_match_usage for select to authenticated using (user_id = (select auth.uid()));

create function public.set_discovery_settings(email_on boolean, phone_on boolean)
returns boolean
language sql security definer set search_path = ''
as $$
  with saved as (
    insert into public.discovery_settings (user_id, by_email, by_phone)
    select (select auth.uid()), coalesce(email_on, false), coalesce(phone_on, false) where (select auth.uid()) is not null
    on conflict (user_id) do update set by_email = excluded.by_email, by_phone = excluded.by_phone, updated_at = now()
    returning 1
  )
  select exists (select 1 from saved);
$$;

-- What the account could be found by, if the person turned it on: whether each identifier is
-- verified. Never the identifiers themselves.
create function public.my_discovery_settings()
returns table ("byEmail" boolean, "byPhone" boolean, "emailVerified" boolean, "phoneVerified" boolean)
language sql stable security definer set search_path = ''
as $$
  select coalesce(d.by_email, false), coalesce(d.by_phone, false),
    u.email is not null and u.email_confirmed_at is not null,
    u.phone is not null and u.phone_confirmed_at is not null
  from auth.users u
  left join public.discovery_settings d on d.user_id = u.id
  where u.id = (select auth.uid());
$$;

-- Matches the caller's chosen contacts against verified, opted-in accounts.
--   emails: lowercased, trimmed addresses.  phones: E.164 digits with a leading +.
-- Returns, for each match, its index in the list it came from ('email' or 'phone') and the
-- account's public profile, plus where the caller stands with them.
create function public.match_contacts(emails text[], phones text[])
returns table (list text, "index" integer, id uuid, handle text, "displayName" text, "avatarURL" text, relationship text)
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  used integer;
begin
  if me is null then
    return;
  end if;
  if coalesce(array_length(emails, 1), 0) + coalesce(array_length(phones, 1), 0) > 500 then
    raise exception 'too many contacts in one request' using errcode = '22023';
  end if;
  insert into public.contact_match_usage (user_id, day, requests) values (me, current_date, 1)
  on conflict (user_id, day) do update set requests = public.contact_match_usage.requests + 1
  returning requests into used;
  if used > 5 then
    raise exception 'contact matching is limited to 5 requests a day' using errcode = '54000';
  end if;
  return query
  with wanted as (
    select 'email'::text as list, (i - 1)::integer as idx, lower(btrim(e)) as value
    from unnest(coalesce(emails, '{}')) with ordinality as t(e, i)
    union all
    select 'phone', (i - 1)::integer, regexp_replace(p, '[^0-9+]', '', 'g')
    from unnest(coalesce(phones, '{}')) with ordinality as t(p, i)
  )
  select w.list, w.idx, pp.id, pp.handle, pp.display_name, pp.avatar_url,
    case
      when f.accepted_at is not null then 'friends'
      when f.requester_id = me then 'outgoing'
      when f.recipient_id = me then 'incoming'
      else 'none'
    end
  from wanted w
  join auth.users u on (
    (w.list = 'email' and u.email_confirmed_at is not null and lower(u.email) = w.value)
    or (w.list = 'phone' and u.phone_confirmed_at is not null and ('+' || ltrim(u.phone, '+')) = w.value)
  )
  join public.discovery_settings d on d.user_id = u.id
    and ((w.list = 'email' and d.by_email) or (w.list = 'phone' and d.by_phone))
  join public.public_profiles pp on pp.id = u.id
  left join public.friendships f on (f.requester_id = me and f.recipient_id = u.id) or (f.recipient_id = me and f.requester_id = u.id)
  where u.id <> me and not init_authorization.is_blocked_with(u.id);
end;
$$;

revoke execute on function public.set_discovery_settings(boolean, boolean) from public, anon, authenticated;
revoke execute on function public.my_discovery_settings() from public, anon, authenticated;
revoke execute on function public.match_contacts(text[], text[]) from public, anon, authenticated;
grant execute on function public.set_discovery_settings(boolean, boolean) to authenticated;
grant execute on function public.my_discovery_settings() to authenticated;
grant execute on function public.match_contacts(text[], text[]) to authenticated;
