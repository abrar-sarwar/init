-- 0045: contact discovery by email only for an address the account has PROVEN (friends beta, security review HIGH).
--
-- Why: the hosted project auto-confirms email sign-ups (no confirmation email is sent), so email_confirmed_at is set
-- for any address typed at sign-up. Someone could register a friend's address, opt in to discovery, and appear as
-- that friend in other people's contact matches. 0013 trusted email_confirmed_at.
--
-- Now an email counts as proven only when a Google or Apple identity on the account verified it (their ID token's
-- email_verified claim, stored by Supabase Auth in auth.identities). Accounts that signed up with email and password
-- can still be found by username and by phone (phone_confirmed_at is only set by a real SMS code).
--
-- When the owner turns real email confirmation on (and a mail provider that reaches people outside the project team),
-- addresses confirmed through it can be trusted again by redefining init_discovery.trusts_confirmed_email() (below).
-- (as postgres, in the SQL editor; addresses auto-confirmed before that remain "confirmed": review them first).
--
-- Non-destructive: replaces two functions with the same signatures and adds two private functions.
-- Rollback: re-run the two function definitions from 0013 and `drop schema init_discovery cascade`.

create schema if not exists init_discovery;
revoke all on schema init_discovery from public, anon, authenticated;

-- The owner's switch. False while the project auto-confirms. To trust addresses confirmed by real confirmation emails:
--   create or replace function init_discovery.trusts_confirmed_email() returns boolean
--     language sql immutable set search_path = '' as $f$ select true $f$;
create or replace function init_discovery.trusts_confirmed_email()
returns boolean
language sql immutable set search_path = ''
as $$ select false $$;
revoke all on function init_discovery.trusts_confirmed_email() from public, anon, authenticated;

-- Whether the account proved it owns this address. Definer: reads auth.identities, which API roles cannot.
create or replace function init_discovery.email_is_proven(account uuid, address text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select address is not null and (
    exists (
      select 1 from auth.identities i
      where i.user_id = account
        and i.provider in ('google', 'apple')
        and lower(i.identity_data ->> 'email') = lower(address)
        and coalesce((i.identity_data ->> 'email_verified')::boolean, false)
    )
    or (
      init_discovery.trusts_confirmed_email()
      and exists (select 1 from auth.users u where u.id = account and u.email_confirmed_at is not null and lower(u.email) = lower(address))
    )
  );
$$;
revoke all on function init_discovery.email_is_proven(uuid, text) from public, anon, authenticated;

-- Same columns as 0013. "emailVerified" now means "can be found by this email".
create or replace function public.my_discovery_settings()
returns table ("byEmail" boolean, "byPhone" boolean, "emailVerified" boolean, "phoneVerified" boolean)
language sql stable security definer set search_path = ''
as $$
  select coalesce(d.by_email, false), coalesce(d.by_phone, false),
    init_discovery.email_is_proven(u.id, u.email),
    u.phone is not null and u.phone_confirmed_at is not null
  from auth.users u
  left join public.discovery_settings d on d.user_id = u.id
  where u.id = (select auth.uid());
$$;

-- As 0013, except the email match requires a proven address.
create or replace function public.match_contacts(emails text[], phones text[])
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
    (w.list = 'email' and lower(u.email) = w.value and init_discovery.email_is_proven(u.id, u.email))
    or (w.list = 'phone' and u.phone_confirmed_at is not null and ('+' || ltrim(u.phone, '+')) = w.value)
  )
  join public.discovery_settings d on d.user_id = u.id
    and ((w.list = 'email' and d.by_email) or (w.list = 'phone' and d.by_phone))
  join public.public_profiles pp on pp.id = u.id
  left join public.friendships f on (f.requester_id = me and f.recipient_id = u.id) or (f.recipient_id = me and f.requester_id = u.id)
  where u.id <> me and not init_authorization.is_blocked_with(u.id);
end;
$$;

revoke execute on function public.my_discovery_settings() from public, anon, authenticated;
revoke execute on function public.match_contacts(text[], text[]) from public, anon, authenticated;
grant execute on function public.my_discovery_settings() to authenticated;
grant execute on function public.match_contacts(text[], text[]) to authenticated;
