-- 0012_group_challenges.sql
-- Challenges among friends, with or without a circle (InItCore.Challenge, ChallengeInvitation).
-- Additive; not applied to any hosted database.
--
-- * A challenge's creator invites people; nobody is enrolled until they accept. Invitations can be
--   declined, and withdrawn while still pending. A member can leave at any time.
-- * Only accepted friends of the creator, or members of the challenge's circle, can be invited,
--   and never anyone blocked with the creator in either direction.
-- * Progress reaches a challenge as contributions, one per (member, progress entry): the same
--   entry sent again replaces itself instead of counting twice. A member writes only their own,
--   only while enrolled, only inside the challenge's dates. Corrections replace the amount.
-- * Ranking is never allowed for sensitive areas (finance, habits, wellness, recovery, sleep),
--   the same rule as InItCore.ChallengePolicy.allowsRanking.
-- * Members see the challenge, who is in it and the totals. Nobody else sees anything.

create table public.group_challenges (
  id uuid primary key,
  creator_id uuid not null references public.profiles (id) on delete cascade,
  circle_id uuid references public.circles (id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 1 and 60),
  detail text not null default '' check (char_length(detail) <= 500),
  kind text not null check (kind in ('collective', 'parallel', 'competitive')),
  -- InItCore.ChallengeMeasure as JSON.
  measure jsonb not null check (jsonb_typeof(measure) = 'object' and octet_length(measure::text) <= 256),
  target numeric not null default 0 check (target >= 0),
  categories text[] not null default '{}',
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint group_challenges_dates check (ends_at > starts_at and ends_at <= starts_at + interval '366 days'),
  constraint group_challenges_no_sensitive_ranking check (
    kind <> 'competitive' or not (categories && array['finance', 'habit_reduction', 'wellness', 'recovery', 'sleep'])
  )
);

create table public.challenge_invitations (
  challenge_id uuid not null references public.group_challenges (id) on delete cascade,
  invitee_id uuid not null references public.profiles (id) on delete cascade,
  invited_by uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'withdrawn')),
  updated_at timestamptz not null default now(),
  primary key (challenge_id, invitee_id)
);

create table public.challenge_members (
  challenge_id uuid not null references public.group_challenges (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  primary key (challenge_id, user_id)
);

create table public.challenge_contributions (
  challenge_id uuid not null references public.group_challenges (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  -- The member's own progress entry this came from (ProgressEntry.id). The same entry is one contribution.
  entry_id uuid not null,
  amount numeric not null check (amount > 0 and amount <= 1000000),
  recorded_at timestamptz not null,
  updated_at timestamptz not null default now(),
  primary key (challenge_id, user_id, entry_id)
);

alter table public.group_challenges enable row level security;
alter table public.challenge_invitations enable row level security;
alter table public.challenge_members enable row level security;
alter table public.challenge_contributions enable row level security;

revoke all on table public.group_challenges from public, anon, authenticated;
revoke all on table public.challenge_invitations from public, anon, authenticated;
revoke all on table public.challenge_members from public, anon, authenticated;
revoke all on table public.challenge_contributions from public, anon, authenticated;
grant select on table public.group_challenges to authenticated;
grant select on table public.challenge_invitations to authenticated;
grant select on table public.challenge_members to authenticated;
grant select on table public.challenge_contributions to authenticated;

-- Helpers: not callable by API roles; they only answer questions about the calling user.

create function init_authorization.is_challenge_member(challenge_ref uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.challenge_members m
    where m.challenge_id = challenge_ref and m.user_id = (select auth.uid()) and m.left_at is null
  );
$$;
revoke execute on function init_authorization.is_challenge_member(uuid) from public, anon, authenticated;
grant execute on function init_authorization.is_challenge_member(uuid) to authenticated;

create function init_authorization.can_see_challenge(challenge_ref uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.group_challenges c
    where c.id = challenge_ref and (
      c.creator_id = (select auth.uid())
      or exists (select 1 from public.challenge_members m where m.challenge_id = c.id and m.user_id = (select auth.uid()))
      or exists (select 1 from public.challenge_invitations i
                 where i.challenge_id = c.id and i.invitee_id = (select auth.uid()) and i.status in ('pending', 'accepted'))
    )
    and not init_authorization.is_blocked_with(c.creator_id)
  );
$$;
revoke execute on function init_authorization.can_see_challenge(uuid) from public, anon, authenticated;
grant execute on function init_authorization.can_see_challenge(uuid) to authenticated;

create policy "group challenges: visible to creator, members and invitees"
  on public.group_challenges for select to authenticated using (init_authorization.can_see_challenge(id));
create policy "challenge invitations: the invitee and the creator"
  on public.challenge_invitations for select to authenticated
  using (invitee_id = (select auth.uid()) or invited_by = (select auth.uid()));
create policy "challenge members: fellow members"
  on public.challenge_members for select to authenticated
  using (init_authorization.can_see_challenge(challenge_id) and not init_authorization.is_blocked_with(user_id));
create policy "challenge contributions: own rows"
  on public.challenge_contributions for select to authenticated using (user_id = (select auth.uid()));

-- API ---------------------------------------------------------------------------------------------

create function public.create_group_challenge(
  challenge_id uuid, challenge_title text, challenge_detail text, challenge_kind text, challenge_measure jsonb,
  challenge_target numeric, challenge_categories text[], challenge_circle uuid, starts timestamptz, ends timestamptz
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null then
    return false;
  end if;
  if challenge_circle is not null and not public.is_circle_member(challenge_circle) then
    return false;
  end if;
  insert into public.group_challenges (id, creator_id, circle_id, title, detail, kind, measure, target, categories, starts_at, ends_at)
  values (challenge_id, me, challenge_circle, btrim(challenge_title), coalesce(challenge_detail, ''), challenge_kind,
    challenge_measure, coalesce(challenge_target, 0), coalesce(challenge_categories, '{}'), starts, ends)
  on conflict (id) do nothing;
  if not found then
    return exists (select 1 from public.group_challenges c where c.id = challenge_id and c.creator_id = me);
  end if;
  insert into public.challenge_members (challenge_id, user_id) values (challenge_id, me);
  return true;
end;
$$;

-- Invites people. Returns how many invitations were made; people who can't be invited are skipped.
create function public.invite_to_challenge(challenge_ref uuid, invitees uuid[])
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  room public.group_challenges;
  added integer;
begin
  select * into room from public.group_challenges c where c.id = challenge_ref;
  if not found or room.creator_id <> me or room.ends_at <= now() then
    return 0;
  end if;
  insert into public.challenge_invitations (challenge_id, invitee_id, invited_by)
  select challenge_ref, p.id, me from unnest(coalesce(invitees, '{}')) as p(id)
  where p.id <> me
    and not init_authorization.is_blocked_with(p.id)
    and (
      exists (select 1 from public.friendships f where f.accepted_at is not null
              and ((f.requester_id = me and f.recipient_id = p.id) or (f.recipient_id = me and f.requester_id = p.id)))
      or (room.circle_id is not null and exists (
        select 1 from public.circle_members m where m.circle_id = room.circle_id and m.user_id = p.id))
    )
    and not exists (select 1 from public.challenge_members m where m.challenge_id = challenge_ref and m.user_id = p.id and m.left_at is null)
  on conflict (challenge_id, invitee_id) do update set status = 'pending', updated_at = now()
    where public.challenge_invitations.status in ('declined', 'withdrawn');
  get diagnostics added = row_count;
  return added;
end;
$$;

-- The invitee answers. Accepting is the only way in.
create function public.respond_to_challenge(challenge_ref uuid, accept boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  update public.challenge_invitations
  set status = case when accept then 'accepted' else 'declined' end, updated_at = now()
  where challenge_id = challenge_ref and invitee_id = me and status = 'pending'
    and exists (select 1 from public.group_challenges c where c.id = challenge_ref and c.ends_at > now()
                and not init_authorization.is_blocked_with(c.creator_id));
  if not found then
    return false;
  end if;
  if accept then
    insert into public.challenge_members (challenge_id, user_id) values (challenge_ref, me)
    on conflict (challenge_id, user_id) do update set left_at = null;
  end if;
  return true;
end;
$$;

create function public.withdraw_challenge_invitation(challenge_ref uuid, invitee uuid)
returns boolean
language sql security definer set search_path = ''
as $$
  with changed as (
    update public.challenge_invitations set status = 'withdrawn', updated_at = now()
    where challenge_id = challenge_ref and invitee_id = invitee and invited_by = (select auth.uid()) and status = 'pending'
    returning 1
  )
  select exists (select 1 from changed);
$$;

create function public.leave_group_challenge(challenge_ref uuid)
returns boolean
language sql security definer set search_path = ''
as $$
  with changed as (
    update public.challenge_members set left_at = now()
    where challenge_id = challenge_ref and user_id = (select auth.uid()) and left_at is null
    returning 1
  )
  select exists (select 1 from changed);
$$;

-- A member records progress from one of their own entries. Sending the same entry again replaces
-- its amount (a correction), it never adds a second contribution.
create function public.record_challenge_contribution(challenge_ref uuid, entry uuid, entry_amount numeric, entry_recorded_at timestamptz)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if not init_authorization.is_challenge_member(challenge_ref) then
    return false;
  end if;
  if not exists (
    select 1 from public.group_challenges c
    where c.id = challenge_ref and entry_recorded_at >= c.starts_at and entry_recorded_at < c.ends_at
      and entry_recorded_at <= now() + interval '5 minutes'
  ) then
    return false;
  end if;
  insert into public.challenge_contributions (challenge_id, user_id, entry_id, amount, recorded_at)
  values (challenge_ref, me, entry, entry_amount, entry_recorded_at)
  on conflict (challenge_id, user_id, entry_id) do update
    set amount = excluded.amount, recorded_at = excluded.recorded_at, updated_at = now();
  return true;
end;
$$;

-- Challenges the caller is in or invited to, with their own invitation status.
create function public.list_group_challenges()
returns table (id uuid, "creatorID" uuid, "circleID" uuid, title text, detail text, kind text, measure jsonb, target numeric,
  categories text[], "startsAt" timestamptz, "endsAt" timestamptz, "createdAt" timestamptz, "myStatus" text)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.creator_id, c.circle_id, c.title, c.detail, c.kind, c.measure, c.target, c.categories, c.starts_at, c.ends_at,
    c.created_at,
    case
      when exists (select 1 from public.challenge_members m where m.challenge_id = c.id and m.user_id = (select auth.uid()) and m.left_at is null)
        then 'member'
      else (select i.status from public.challenge_invitations i where i.challenge_id = c.id and i.invitee_id = (select auth.uid()))
    end
  from public.group_challenges c
  where init_authorization.can_see_challenge(c.id)
  order by c.ends_at;
$$;

-- Each current member's total, for members only. Blocked people are left out of what the caller sees.
create function public.group_challenge_standings(challenge_ref uuid)
returns table ("userID" uuid, "displayName" text, total numeric, "joinedAt" timestamptz)
language sql stable security definer set search_path = ''
as $$
  select m.user_id, p.display_name, coalesce(sum(x.amount), 0), m.joined_at
  from public.challenge_members m
  join public.public_profiles p on p.id = m.user_id
  left join public.challenge_contributions x on x.challenge_id = m.challenge_id and x.user_id = m.user_id
  where m.challenge_id = challenge_ref and m.left_at is null
    and init_authorization.is_challenge_member(challenge_ref)
  group by m.user_id, p.display_name, m.joined_at
  order by m.joined_at, m.user_id;
$$;

-- Invitations the creator made, with where each stands.
create function public.list_challenge_invitations(challenge_ref uuid)
returns table ("inviteeID" uuid, status text)
language sql stable security definer set search_path = ''
as $$
  select i.invitee_id, i.status from public.challenge_invitations i
  where i.challenge_id = challenge_ref and i.invited_by = (select auth.uid());
$$;

revoke execute on function public.create_group_challenge(uuid, text, text, text, jsonb, numeric, text[], uuid, timestamptz, timestamptz) from public, anon, authenticated;
revoke execute on function public.invite_to_challenge(uuid, uuid[]) from public, anon, authenticated;
revoke execute on function public.respond_to_challenge(uuid, boolean) from public, anon, authenticated;
revoke execute on function public.withdraw_challenge_invitation(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.leave_group_challenge(uuid) from public, anon, authenticated;
revoke execute on function public.record_challenge_contribution(uuid, uuid, numeric, timestamptz) from public, anon, authenticated;
revoke execute on function public.list_group_challenges() from public, anon, authenticated;
revoke execute on function public.group_challenge_standings(uuid) from public, anon, authenticated;
revoke execute on function public.list_challenge_invitations(uuid) from public, anon, authenticated;
grant execute on function public.create_group_challenge(uuid, text, text, text, jsonb, numeric, text[], uuid, timestamptz, timestamptz) to authenticated;
grant execute on function public.invite_to_challenge(uuid, uuid[]) to authenticated;
grant execute on function public.respond_to_challenge(uuid, boolean) to authenticated;
grant execute on function public.withdraw_challenge_invitation(uuid, uuid) to authenticated;
grant execute on function public.leave_group_challenge(uuid) to authenticated;
grant execute on function public.record_challenge_contribution(uuid, uuid, numeric, timestamptz) to authenticated;
grant execute on function public.list_group_challenges() to authenticated;
grant execute on function public.group_challenge_standings(uuid) to authenticated;
grant execute on function public.list_challenge_invitations(uuid) to authenticated;
