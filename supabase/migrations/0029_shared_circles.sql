-- 0029_shared_circles.sql
-- Circles that two accounts on two phones can really share (docs/adr/0029-shared-circles.md). Not applied to any hosted
-- database by this change. Additive except for three tightenings of 0001/0015 policies, listed at the end.
--
-- Until now the app kept circles on the device (`LocalCircleRepository`); the server had the tables and RLS but nothing
-- could invite, redeem, request, approve, remove or list people safely. This migration adds exactly that, and nothing
-- the client sends is trusted for membership or role: every admission goes through a trigger that enforces the member
-- limit and blocked pairs, whichever path (RPC, owner insert, approved self-join) wrote the row.
--
-- Shape:
--   circles                        + about, rules, member_limit, theme_id, leaderboard_enabled, is_official (clients can
--                                    never set is_official; a limit below the current membership is refused).
--   circle_invites                 one secret code per circle (10 characters from a 32-letter alphabet without 0/O/1/I,
--                                    ~50 bits, generated here, never by the client). Readable only by members of circles
--                                    that accept codes (public, invite_only). Written only by the functions below.
--   circle_invite_attempts         the rate-limit ledger for redeem_circle_invite (failures only; own rows readable).
--   redeem_circle_invite(code)     the only way a code admits anyone. One uniform failure (null) for a wrong code, a
--                                    circle that does not accept codes, a full circle and a blocked pair.
--   join_public_circle, request_to_join_circle, pending_circle_requests, resolve_circle_request, leave_circle,
--   remove_circle_member, transfer_circle_ownership, regenerate_circle_invite, circle_members_public,
--   my_circles / discoverable_circles / circle_detail (typed `circle_card` rows, never an invite code),
--   adopt_local_circle             idempotent upload of a circle made on this device before circles synced.
--
-- Known limitation: circle PHOTOS (identity_kind = 'image') still need the avatar upload path of 0015; the app keeps the
-- file on the device and sends the picture as the default emblem until that is wired. Circle chat is device-local.

-- 1. Columns --------------------------------------------------------------------------------------------------------

alter table public.circles
  add column about text
    constraint circles_about_length check (about is null or char_length(about) <= 2000),
  add column rules text
    constraint circles_rules_length check (rules is null or char_length(rules) <= 2000),
  add column member_limit integer
    constraint circles_member_limit_range check (member_limit is null or member_limit between 1 and 100000),
  add column theme_id text
    constraint circles_theme_id_format check (theme_id is null or theme_id ~ '^[a-z0-9_]{1,32}$'),
  add column leaderboard_enabled boolean,
  add column is_official boolean not null default false;

comment on column public.circles.is_official is 'Set by the service role only; the guard below resets any client value.';
comment on column public.circles.member_limit is 'Null means no limit. Enforced by circle_members_enforce_admission, never by the client.';

-- 2. Invite codes ---------------------------------------------------------------------------------------------------

create table public.circle_invites (
  circle_id uuid primary key references public.circles (id) on delete cascade,
  code text not null
    constraint circle_invites_code_format check (code ~ '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{10}$'),
  rotated_at timestamptz not null default now(),
  constraint circle_invites_code_unique unique (code)
);
comment on table public.circle_invites is
  'Per-circle invite code. Read by members of circles that accept codes; written only by SECURITY DEFINER functions.';

create table public.circle_invite_attempts (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  attempted_at timestamptz not null default now()
);
create index circle_invite_attempts_user_idx on public.circle_invite_attempts (user_id, attempted_at desc);
comment on table public.circle_invite_attempts is
  'Failed redeem_circle_invite attempts, for the per-user rate limit. Holds no code and no circle.';

alter table public.circle_invites enable row level security;
alter table public.circle_invite_attempts enable row level security;
revoke all on table public.circle_invites from public, anon, authenticated;
revoke all on table public.circle_invite_attempts from public, anon, authenticated;
grant select on table public.circle_invites to authenticated;
grant select on table public.circle_invite_attempts to authenticated;

-- Whether a circle's visibility lets a code admit people. A helper in the private schema so the policy below does
-- not depend on the caller being able to read the circles row.
create or replace function init_authorization.circle_accepts_codes(target uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.circles c where c.id = target and c.visibility in ('public', 'invite_only'));
$$;
revoke execute on function init_authorization.circle_accepts_codes(uuid) from public, anon, authenticated;
grant execute on function init_authorization.circle_accepts_codes(uuid) to authenticated;

create policy "circle invites: members of circles that accept codes"
  on public.circle_invites for select
  to authenticated
  using (public.is_circle_member(circle_id) and init_authorization.circle_accepts_codes(circle_id));

create policy "circle invite attempts: own rows"
  on public.circle_invite_attempts for select
  to authenticated
  using (user_id = (select auth.uid()));

-- 32 symbols, a power of two, so `byte % 32` is unbiased. gen_random_uuid() is a CSPRNG; bytes 6 and 8 carry the
-- version/variant bits and are skipped.
create or replace function init_authorization.make_circle_invite_code()
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  idx constant integer[] := array[0, 1, 2, 3, 4, 5, 7, 9, 10, 11];
  raw bytea;
  result text := '';
  i integer;
begin
  loop
    raw := uuid_send(gen_random_uuid());
    result := '';
    foreach i in array idx loop
      result := result || substr(alphabet, (get_byte(raw, i) % 32) + 1, 1);
    end loop;
    exit when not exists (select 1 from public.circle_invites c where c.code = result);
  end loop;
  return result;
end;
$$;
revoke execute on function init_authorization.make_circle_invite_code() from public, anon, authenticated;

create or replace function public.handle_new_circle_invite()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.circle_invites (circle_id, code)
  values (new.id, init_authorization.make_circle_invite_code())
  on conflict (circle_id) do nothing;
  return new;
end;
$$;
revoke execute on function public.handle_new_circle_invite() from public, anon, authenticated;

create trigger on_circle_created_invite
  after insert on public.circles
  for each row execute function public.handle_new_circle_invite();

-- Circles that already exist get a code too.
do $$
declare c record;
begin
  for c in select id from public.circles x where not exists (select 1 from public.circle_invites i where i.circle_id = x.id) loop
    insert into public.circle_invites (circle_id, code) values (c.id, init_authorization.make_circle_invite_code());
  end loop;
end $$;

-- 3. Guards on the circle row and on admission ----------------------------------------------------------------------

-- Clients (the `authenticated` role) can never mark a circle official, never exceed 50 circles, and never set a
-- member limit below the people already in the circle.
create or replace function public.guard_circle_shared_fields()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if current_user = 'authenticated' then
    if tg_op = 'INSERT' then
      new.is_official := false;
      if (select count(*) from public.circles c where c.owner_id = new.owner_id) >= 50 then
        raise exception 'too_many_circles' using errcode = 'P0001';
      end if;
    else
      new.is_official := old.is_official;
    end if;
  end if;
  if tg_op = 'UPDATE' and new.member_limit is not null
     and new.member_limit is distinct from old.member_limit
     and new.member_limit < (select count(*) from public.circle_members m where m.circle_id = new.id) then
    raise exception 'limit_below_members' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke execute on function public.guard_circle_shared_fields() from public, anon, authenticated;

create trigger circles_guard_shared_fields
  before insert or update on public.circles
  for each row execute function public.guard_circle_shared_fields();

-- True when `who` is blocked with (either direction) the owner or an admin of the circle. Takes the person explicitly,
-- so it can run for the person being admitted as well as for the caller.
create or replace function init_authorization.blocked_with_circle_staff(target uuid, who uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.circle_members s
    join public.user_blocks b
      on (b.blocker_id = who and b.blocked_id = s.user_id) or (b.blocker_id = s.user_id and b.blocked_id = who)
    where s.circle_id = target and s.role in ('owner', 'admin') and s.user_id <> who
  );
$$;
revoke execute on function init_authorization.blocked_with_circle_staff(uuid, uuid) from public, anon, authenticated;

-- The one choke point for every membership insert, whoever wrote it: owner insert, approved self-join, or a function
-- below. The circle row is locked while the count is taken, so two concurrent joins cannot both take the last seat.
create or replace function public.enforce_circle_admission()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  seats integer;
begin
  if new.role = 'owner' then
    return new; -- the creation trigger's row
  end if;
  select c.member_limit into seats from public.circles c where c.id = new.circle_id for update;
  if not found then
    return new; -- the foreign key reports the missing circle
  end if;
  if exists (select 1 from public.circle_members m where m.circle_id = new.circle_id and m.user_id = new.user_id) then
    return new; -- unique constraint decides (on conflict do nothing is a no-op)
  end if;
  if seats is not null and (select count(*) from public.circle_members m where m.circle_id = new.circle_id) >= seats then
    raise exception 'circle_full' using errcode = 'P0001';
  end if;
  if init_authorization.blocked_with_circle_staff(new.circle_id, new.user_id) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke execute on function public.enforce_circle_admission() from public, anon, authenticated;

create trigger circle_members_enforce_admission
  before insert on public.circle_members
  for each row execute function public.enforce_circle_admission();

-- 0001's consume trigger demands an approved request (or the owner as the writer). Functions in this migration admit
-- people on their own authority after checking the rules themselves, and say so with a transaction-local marker that
-- names exactly one (circle, person) pair. Nothing but those functions sets it; PostgREST exposes no way to.
create or replace function public.consume_circle_join_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  consumed integer;
begin
  delete from public.circle_join_requests r
  where r.circle_id = new.circle_id
    and r.user_id = new.user_id
    and r.status = 'approved';
  get diagnostics consumed = row_count;

  if consumed = 0
     and new.role <> 'owner'
     and current_setting('init.circle_admission', true) is distinct from new.circle_id::text || ':' || new.user_id::text
     and not exists (
       select 1 from public.circles c
       where c.id = new.circle_id and c.owner_id = (select auth.uid())
     ) then
    raise exception 'no approved join request to consume for this membership'
      using errcode = 'insufficient_privilege';
  end if;

  delete from public.circle_join_requests r
  where r.circle_id = new.circle_id
    and r.user_id = new.user_id;
  return new;
end;
$$;
revoke execute on function public.consume_circle_join_request() from public, anon, authenticated;

create or replace function init_authorization.admit_circle_member(target uuid, member uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform set_config('init.circle_admission', target::text || ':' || member::text, true);
  insert into public.circle_members (circle_id, user_id, role) values (target, member, 'member')
  on conflict (circle_id, user_id) do nothing;
  perform set_config('init.circle_admission', '', true);
end;
$$;
revoke execute on function init_authorization.admit_circle_member(uuid, uuid) from public, anon, authenticated;

-- 4. Reading ---------------------------------------------------------------------------------------------------------

create type public.circle_card as (
  id uuid,
  owner_id uuid,
  name text,
  tagline text,
  about text,
  rules text,
  visibility text,
  member_count integer,
  member_limit integer,
  focus_categories text[],
  message_of_the_day text,
  theme_id text,
  pod_style_id text,
  pod_decoration_id text,
  identity_kind text,
  avatar_path text,
  emblem_id text,
  background_color_id text,
  foreground_color_id text,
  pattern_id text,
  initials text,
  is_official boolean,
  leaderboard_enabled boolean,
  created_at timestamptz,
  my_role text,
  my_request_pending boolean
);

-- mode: 'mine' (circles the caller belongs to), 'discover' (public and request_only circles whose owner is not blocked
-- with the caller), 'one' (a circle the caller belongs to, or a discoverable one). A private or invite-only circle is
-- invisible to anyone who is not in it. No mode returns an invite code: they live in circle_invites.
create or replace function init_authorization.circle_cards(mode text, target uuid)
returns setof public.circle_card
language sql
stable
security definer
set search_path = ''
as $$
  select c.id, c.owner_id, c.name, c.tagline, c.about, c.rules, c.visibility,
         (select count(*)::integer from public.circle_members x where x.circle_id = c.id),
         c.member_limit, c.focus_categories, c.message_of_the_day, c.theme_id, c.pod_style_id, c.pod_decoration_id,
         c.identity_kind, c.avatar_path, c.emblem_id, c.background_color_id, c.foreground_color_id, c.pattern_id, c.initials,
         c.is_official, c.leaderboard_enabled, c.created_at,
         mine.role,
         exists (select 1 from public.circle_join_requests r
                 where r.circle_id = c.id and r.user_id = (select auth.uid()) and r.status = 'pending')
  from public.circles c
  left join public.circle_members mine on mine.circle_id = c.id and mine.user_id = (select auth.uid())
  where case mode
    when 'mine' then mine.user_id is not null
    when 'one' then c.id = target and (
      mine.user_id is not null
      or (c.visibility in ('public', 'request_only') and not public.is_blocked_with(c.owner_id)))
    when 'discover' then c.visibility in ('public', 'request_only') and not public.is_blocked_with(c.owner_id)
    else false
  end
  order by
    case when mode = 'discover' then (select count(*) from public.circle_members x where x.circle_id = c.id) end desc nulls last,
    c.created_at, c.id
  limit case when mode = 'discover' then 100 else 500 end;
$$;
revoke execute on function init_authorization.circle_cards(text, uuid) from public, anon, authenticated;

create or replace function public.my_circles()
returns setof public.circle_card
language sql stable security definer set search_path = ''
as $$ select * from init_authorization.circle_cards('mine', null); $$;

create or replace function public.discoverable_circles()
returns setof public.circle_card
language sql stable security definer set search_path = ''
as $$ select * from init_authorization.circle_cards('discover', null); $$;

create or replace function public.circle_detail(target_circle_id uuid)
returns setof public.circle_card
language sql stable security definer set search_path = ''
as $$ select * from init_authorization.circle_cards('one', target_circle_id); $$;

-- Members of a circle, with their public profile, for fellow members only. Nobody blocked with the caller (either
-- direction) appears, whatever their role: there is no moderation exception here, as for circle_pod.
create or replace function public.circle_members_public(target_circle_id uuid)
returns table (user_id uuid, member_role text, joined_at timestamptz, handle text, display_name text, avatar_url text)
language sql
stable
security definer
set search_path = ''
as $$
  select m.user_id, m.role, m.created_at, p.handle, p.display_name, p.avatar_url
  from public.circle_members m
  join public.profiles p on p.id = m.user_id
  where m.circle_id = target_circle_id
    and public.is_circle_member(target_circle_id)
    and (m.user_id = (select auth.uid()) or not public.is_blocked_with(m.user_id))
  order by case m.role when 'owner' then 0 when 'admin' then 1 else 2 end, m.created_at, m.user_id
  limit 500;
$$;

-- 5. Admission and membership ----------------------------------------------------------------------------------------

create or replace function public.redeem_circle_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  normalized text;
  target uuid;
begin
  if me is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  delete from public.circle_invite_attempts a where a.user_id = me and a.attempted_at < now() - interval '1 day';
  if (select count(*) from public.circle_invite_attempts a
      where a.user_id = me and a.attempted_at > now() - interval '10 minutes') >= 8 then
    raise exception 'rate_limited' using errcode = 'P0001';
  end if;

  normalized := upper(regexp_replace(coalesce(invite_code, ''), '[\s-]', '', 'g'));
  select i.circle_id into target
  from public.circle_invites i
  join public.circles c on c.id = i.circle_id
  where i.code = normalized and c.visibility in ('public', 'invite_only');

  if target is not null and exists (select 1 from public.circle_members m where m.circle_id = target and m.user_id = me) then
    return target; -- already a member: success, nothing changes
  end if;

  if target is not null
     and not init_authorization.blocked_with_circle_staff(target, me)
     and not exists (
       select 1 from public.circles c
       where c.id = target and c.member_limit is not null
         and (select count(*) from public.circle_members m where m.circle_id = c.id) >= c.member_limit) then
    begin
      perform init_authorization.admit_circle_member(target, me);
      return target;
    exception when others then
      -- A seat taken between the check and the insert reads like any other failure.
      null;
    end;
  end if;

  insert into public.circle_invite_attempts (user_id) values (me);
  return null;
end;
$$;

create or replace function public.join_public_circle(target_circle_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  vis text;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  select c.visibility into vis from public.circles c where c.id = target_circle_id;
  if vis is null then raise exception 'no_such_circle' using errcode = 'P0002'; end if;
  if exists (select 1 from public.circle_members m where m.circle_id = target_circle_id and m.user_id = me) then
    return;
  end if;
  if vis <> 'public' or init_authorization.blocked_with_circle_staff(target_circle_id, me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  perform init_authorization.admit_circle_member(target_circle_id, me); -- the admission trigger raises circle_full
end;
$$;

create or replace function public.request_to_join_circle(target_circle_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  vis text;
  seats integer;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  select c.visibility, c.member_limit into vis, seats from public.circles c where c.id = target_circle_id;
  if vis is null then raise exception 'no_such_circle' using errcode = 'P0002'; end if;
  if exists (select 1 from public.circle_members m where m.circle_id = target_circle_id and m.user_id = me) then
    return;
  end if;
  if vis <> 'request_only' or init_authorization.blocked_with_circle_staff(target_circle_id, me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if seats is not null and (select count(*) from public.circle_members m where m.circle_id = target_circle_id) >= seats then
    raise exception 'circle_full' using errcode = 'P0001';
  end if;
  if (select count(*) from public.circle_join_requests r where r.user_id = me and r.status = 'pending') >= 20 then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  -- A decided-and-declined row is final (0001's guard), so asking again starts a new request.
  delete from public.circle_join_requests r where r.circle_id = target_circle_id and r.user_id = me and r.status = 'declined';
  insert into public.circle_join_requests (circle_id, user_id) values (target_circle_id, me)
  on conflict (circle_id, user_id) do nothing;
end;
$$;

create or replace function public.pending_circle_requests(target_circle_id uuid)
returns table (user_id uuid, handle text, display_name text, requested_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select r.user_id, p.handle, p.display_name, r.created_at
  from public.circle_join_requests r
  join public.profiles p on p.id = r.user_id
  where r.circle_id = target_circle_id
    and r.status = 'pending'
    and public.is_circle_admin(target_circle_id)
    and not public.is_blocked_with(r.user_id)
  order by r.created_at, r.user_id
  limit 200;
$$;

create or replace function public.resolve_circle_request(target_circle_id uuid, applicant uuid, approve boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if not public.is_circle_admin(target_circle_id) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if not exists (select 1 from public.circle_join_requests r
                 where r.circle_id = target_circle_id and r.user_id = applicant and r.status = 'pending') then
    raise exception 'no_such_request' using errcode = 'P0001';
  end if;
  if approve then
    -- Raises circle_full / not_allowed; the transaction then leaves the request pending.
    perform init_authorization.admit_circle_member(target_circle_id, applicant);
  end if;
  delete from public.circle_join_requests r where r.circle_id = target_circle_id and r.user_id = applicant;
end;
$$;

create or replace function public.leave_circle(target_circle_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if exists (select 1 from public.circle_members m where m.circle_id = target_circle_id and m.user_id = me and m.role = 'owner') then
    raise exception 'owner_cannot_leave' using errcode = 'P0001';
  end if;
  delete from public.circle_members m where m.circle_id = target_circle_id and m.user_id = me;
end;
$$;

-- The owner removes anyone but themself; an admin removes plain members only; nobody removes an owner.
create or replace function public.remove_circle_member(target_circle_id uuid, member uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  my_role text;
  their_role text;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  select m.role into my_role from public.circle_members m where m.circle_id = target_circle_id and m.user_id = me;
  if my_role is null or my_role = 'member' or member = me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select m.role into their_role from public.circle_members m where m.circle_id = target_circle_id and m.user_id = member;
  if their_role is null then
    return;
  end if;
  if their_role = 'owner' or (my_role = 'admin' and their_role <> 'member') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.circle_members m where m.circle_id = target_circle_id and m.user_id = member;
end;
$$;

create or replace function public.transfer_circle_ownership(target_circle_id uuid, new_owner uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  perform 1 from public.circles c where c.id = target_circle_id and c.owner_id = me for update;
  if not found or new_owner = me
     or not exists (select 1 from public.circle_members m where m.circle_id = target_circle_id and m.user_id = new_owner) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  update public.circles set owner_id = new_owner where id = target_circle_id;
  update public.circle_members set role = 'owner' where circle_id = target_circle_id and user_id = new_owner;
  update public.circle_members set role = 'admin' where circle_id = target_circle_id and user_id = me;
end;
$$;

create or replace function public.regenerate_circle_invite(target_circle_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  fresh text;
begin
  if (select auth.uid()) is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if not public.is_circle_admin(target_circle_id) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  fresh := init_authorization.make_circle_invite_code();
  insert into public.circle_invites (circle_id, code) values (target_circle_id, fresh)
  on conflict (circle_id) do update set code = excluded.code, rotated_at = now();
  return fresh;
end;
$$;

-- 6. Circles made on a device before circles synced ------------------------------------------------------------------
-- The caller becomes the owner of a circle with the id the device already uses, so every local reference stays valid.
-- Safe because it grants nothing a plain insert (0001 "circles: owners create") does not: the same constraints and the
-- 0029 guards apply. Idempotent: the caller's own circle answers 'exists'; an id owned by someone else is refused.
create or replace function public.adopt_local_circle(
  circle_id uuid,
  circle_name text,
  circle_visibility text,
  circle_tagline text,
  circle_about text,
  circle_rules text,
  circle_member_limit integer,
  circle_categories text[],
  circle_theme_id text,
  circle_leaderboard boolean,
  circle_created_at timestamptz
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  existing uuid;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  select c.owner_id into existing from public.circles c where c.id = circle_id;
  if existing is not null then
    if existing = me then return 'exists'; end if;
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if circle_visibility not in ('private', 'public', 'request_only', 'invite_only') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if (select count(*) from public.circles c where c.owner_id = me) >= 50 then
    raise exception 'too_many_circles' using errcode = 'P0001';
  end if;
  insert into public.circles (id, owner_id, name, visibility, tagline, about, rules, member_limit, focus_categories,
                              theme_id, leaderboard_enabled, created_at)
  values (circle_id, me, circle_name, circle_visibility, circle_tagline, circle_about, circle_rules, circle_member_limit,
          coalesce(circle_categories, '{}'), circle_theme_id, circle_leaderboard, least(coalesce(circle_created_at, now()), now()));
  return 'created';
end;
$$;

-- 7. Privileges ------------------------------------------------------------------------------------------------------

revoke execute on function public.redeem_circle_invite(text) from public, anon;
revoke execute on function public.join_public_circle(uuid) from public, anon;
revoke execute on function public.request_to_join_circle(uuid) from public, anon;
revoke execute on function public.pending_circle_requests(uuid) from public, anon;
revoke execute on function public.resolve_circle_request(uuid, uuid, boolean) from public, anon;
revoke execute on function public.leave_circle(uuid) from public, anon;
revoke execute on function public.remove_circle_member(uuid, uuid) from public, anon;
revoke execute on function public.transfer_circle_ownership(uuid, uuid) from public, anon;
revoke execute on function public.regenerate_circle_invite(uuid) from public, anon;
revoke execute on function public.circle_members_public(uuid) from public, anon;
revoke execute on function public.my_circles() from public, anon;
revoke execute on function public.discoverable_circles() from public, anon;
revoke execute on function public.circle_detail(uuid) from public, anon;
revoke execute on function public.adopt_local_circle(uuid, text, text, text, text, text, integer, text[], text, boolean, timestamptz) from public, anon;
grant execute on function public.redeem_circle_invite(text) to authenticated;
grant execute on function public.join_public_circle(uuid) to authenticated;
grant execute on function public.request_to_join_circle(uuid) to authenticated;
grant execute on function public.pending_circle_requests(uuid) to authenticated;
grant execute on function public.resolve_circle_request(uuid, uuid, boolean) to authenticated;
grant execute on function public.leave_circle(uuid) to authenticated;
grant execute on function public.remove_circle_member(uuid, uuid) to authenticated;
grant execute on function public.transfer_circle_ownership(uuid, uuid) to authenticated;
grant execute on function public.regenerate_circle_invite(uuid) to authenticated;
grant execute on function public.circle_members_public(uuid) to authenticated;
grant execute on function public.my_circles() to authenticated;
grant execute on function public.discoverable_circles() to authenticated;
grant execute on function public.circle_detail(uuid) to authenticated;
grant execute on function public.adopt_local_circle(uuid, text, text, text, text, text, integer, text[], text, boolean, timestamptz) to authenticated;
-- The card type is a plain composite (no table behind it); keep it out of anon's reach too.
revoke usage on type public.circle_card from public, anon;
grant usage on type public.circle_card to authenticated;

-- 8. Tightening of earlier policies ----------------------------------------------------------------------------------

-- (a) A discoverable circle is not shown to someone blocked with its owner (either direction).
alter policy "circles: members read; discoverable circles readable by all"
  on public.circles
  using (
    owner_id = (select auth.uid())
    or public.is_circle_member(id)
    or (visibility in ('public', 'request_only') and not init_authorization.is_blocked_with(owner_id))
  );

-- (b) An admin removes plain members only (0001 let an admin delete another admin). The owner removes anyone but the
-- owner row; people always leave on their own. The member-limit and block rules above apply to inserts only.
alter policy "circle_members: members leave; owner and admins remove members"
  on public.circle_members
  using (
    role <> 'owner'
    and (
      user_id = (select auth.uid())
      or public.is_circle_owner(circle_id)
      or (public.is_circle_admin(circle_id) and role = 'member')
    )
  );
