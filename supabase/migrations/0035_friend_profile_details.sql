-- 0035_friend_profile_details.sql
-- A friend's profile (ADR 0041): their banner and Milo, what you share with them, the achievements they show their
-- friends and the goals they shared with a circle you are both in. Applies after 0034 (pictures are object paths in
-- the private `profile-media` bucket). NOT applied to any database, local or hosted.
-- supabase/tests/friend_profile_details.sql checks each rule on a disposable database.
--
-- Who sees what:
-- * Non-friends see name, handle, bio and profile picture only. `public_profiles.banner_url` and the banner objects
--   in `profile-media` are now readable by the owner and accepted friends only (avatars stay readable to anyone
--   signed in who isn't blocked).
-- * Nothing crosses a block, in either direction, and a block now ends any friendship (trigger on `user_blocks`).
-- * Milo: only when the owner allows it (`profiles.shows_milo_to_others`).
-- * Pictures are returned as object paths, and only when the stored value is a well-formed picture of that kind in
--   that person's own folder (`public.is_profile_media_path`).
-- * Achievements: only unlocks the owner set to 'friends', never a health-derived one.
-- * Goals: only goals that are not private, not archived and shared (`goal_circle_shares`) with a circle both people
--   are members of, never one filled in from Health. A private goal is not returned in any form. Progress counts no
--   Health entry; the period is the goal's own time zone (UTC when it has none); "done" also comes from the owner's
--   own `goal_period_completions` row for the current period when there is one.
-- * Group challenges: both are joined or paused (not left or removed), it hasn't ended, isn't completed, and its end
--   (`ends_at`, and `end_day` for commitments) is still ahead; never where the friend hides their name.
-- * Mutual friends: accepted friends of both, minus anyone blocked with the viewer or with the friend.
-- * Never: email, health data, location, private goals or anything about non-mutual friends.

-- 1. Accepted friendship, as a predicate on the caller ----------------------------------------------------------------------
create function init_authorization.is_accepted_friend(other uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and other is not null
    and other <> (select auth.uid())
    and not init_authorization.is_blocked_with(other)
    and exists (
      select 1 from public.friendships f
      where f.accepted_at is not null
        and ((f.requester_id = (select auth.uid()) and f.recipient_id = other)
          or (f.recipient_id = (select auth.uid()) and f.requester_id = other))
    );
$$;
revoke execute on function init_authorization.is_accepted_friend(uuid) from public, anon, authenticated;
grant execute on function init_authorization.is_accepted_friend(uuid) to authenticated;

-- 2. A banner is for the owner and accepted friends only ------------------------------------------------------------------
-- Same columns in the same order as 0024; only `banner_url` changes.
create or replace view public.public_profiles as
  select p.id, p.handle, p.display_name, p.bio, p.avatar_url,
    case when p.id = (select auth.uid()) or init_authorization.is_accepted_friend(p.id) then p.banner_url end as banner_url,
    init_authorization.visible_cosmetic(p.id, p.equipped_frame_id) as equipped_frame_id,
    init_authorization.visible_cosmetic(p.id, p.equipped_banner_id) as equipped_banner_id
  from public.profiles p
  where not init_authorization.is_blocked_with(p.id);

-- Whether the caller may read `object_name` as someone else's picture: a current avatar of someone not blocked
-- either way, or a current banner of an accepted friend. Reveals nothing else.
create function init_authorization.can_read_profile_media(object_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = public.profile_media_owner(object_name)
      and not init_authorization.is_blocked_with(p.id)
      and (
        (p.avatar_url = object_name and public.is_profile_media_path(object_name, p.id, 'avatar'))
        or (p.banner_url = object_name and public.is_profile_media_path(object_name, p.id, 'banner')
            and init_authorization.is_accepted_friend(p.id))
      )
  );
$$;
revoke execute on function init_authorization.can_read_profile_media(text) from public, anon, authenticated;
grant execute on function init_authorization.can_read_profile_media(text) to authenticated;

drop policy "profile-media: current pictures readable unless blocked" on storage.objects;
create policy "profile-media: current avatars and friends' banners unless blocked"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'profile-media'
    and public.profile_media_owner(name) is not null
    and init_authorization.can_read_profile_media(name)
  );

-- 3. A block ends any friendship, whoever blocks ----------------------------------------------------------------------
create function init_authorization.end_friendship_on_block()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.friendships f
  where (f.requester_id = new.blocker_id and f.recipient_id = new.blocked_id)
     or (f.requester_id = new.blocked_id and f.recipient_id = new.blocker_id);
  return new;
end;
$$;
revoke execute on function init_authorization.end_friendship_on_block() from public, anon, authenticated;
create trigger user_blocks_end_friendship
  after insert on public.user_blocks
  for each row execute function init_authorization.end_friendship_on_block();

-- Friendships that already span a block end now.
delete from public.friendships f
where exists (
  select 1 from public.user_blocks b
  where (b.blocker_id = f.requester_id and b.blocked_id = f.recipient_id)
     or (b.blocker_id = f.recipient_id and b.blocked_id = f.requester_id)
);

-- 4. Friends carry their banner and Milo once the friendship is accepted ---------------------------------------------------
-- Keys are only appended to the person object; older apps ignore them. Pictures are object paths, checked again here.
create or replace function public.list_friend_connections()
returns table (person jsonb, status text)
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('id', p.id, 'handle', p.handle, 'displayName', p.display_name, 'bio', p.bio,
      'avatarURL', case when public.is_profile_media_path(o.avatar_url, o.id, 'avatar') then o.avatar_url end,
      'equippedFrameID', case when f.accepted_at is not null then p.equipped_frame_id end,
      'equippedBannerID', case when f.accepted_at is not null then p.equipped_banner_id end,
      'bannerURL', case when f.accepted_at is not null and public.is_profile_media_path(o.banner_url, o.id, 'banner')
                        then o.banner_url end,
      'showsMilo', f.accepted_at is not null and o.shows_milo_to_others,
      'miloAppearance', case when f.accepted_at is not null and o.shows_milo_to_others then o.milo_appearance end),
    case when f.accepted_at is not null then 'friends'
         when f.requester_id = (select auth.uid()) then 'outgoing' else 'incoming' end
  from public.friendships f
  join public.public_profiles p on p.id = case when f.requester_id = (select auth.uid()) then f.recipient_id else f.requester_id end
  join public.profiles o on o.id = p.id
  where (select auth.uid()) in (f.requester_id, f.recipient_id)
  order by lower(p.handle);
$$;

-- 5. The profile details --------------------------------------------------------------------------------------------------
-- Returns null unless `friend` is an accepted friend of the caller and neither has blocked the other. Keys match
-- InItCore.FriendProfileDetails.
create function public.friend_profile_details(friend uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  result jsonb;
begin
  if me is null or not init_authorization.is_accepted_friend(friend) then
    return null;
  end if;

  with shared_circles as (
    select c.id, c.name
    from public.circles c
    where exists (select 1 from public.circle_members m where m.circle_id = c.id and m.user_id = me)
      and exists (select 1 from public.circle_members m where m.circle_id = c.id and m.user_id = friend)
  ),
  shared_challenges as (
    select g.id, g.title, g.start_day is not null as is_commitment
    from public.group_challenges g
    join public.challenge_members a on a.challenge_id = g.id and a.user_id = me
    join public.challenge_members b on b.challenge_id = g.id and b.user_id = friend
    where a.state in ('joined', 'paused') and a.left_at is null
      and b.state in ('joined', 'paused') and b.left_at is null
      and not b.hides_name
      and g.ended_at is null and g.completed_at is null
      and g.ends_at > now()
      and (g.end_day is null or g.end_day >= (now() at time zone 'Etc/GMT+12')::date)
  ),
  -- The viewer's accepted friends who are also the friend's, from the two friendship lists only.
  my_friends as (
    select case when f.requester_id = me then f.recipient_id else f.requester_id end as id
    from public.friendships f
    where f.accepted_at is not null and me in (f.requester_id, f.recipient_id)
  ),
  their_friends as (
    select case when f.requester_id = friend then f.recipient_id else f.requester_id end as id
    from public.friendships f
    where f.accepted_at is not null and friend in (f.requester_id, f.recipient_id)
  ),
  mutual_ids as (
    select m.id from my_friends m join their_friends t on t.id = m.id
    where m.id not in (me, friend)
      and not init_authorization.is_blocked_with(m.id)
      and not exists (
        select 1 from public.user_blocks b
        where (b.blocker_id = friend and b.blocked_id = m.id) or (b.blocker_id = m.id and b.blocked_id = friend)
      )
  ),
  mutual as (
    select p.id, p.handle, p.display_name,
      case when public.is_profile_media_path(p.avatar_url, p.id, 'avatar') then p.avatar_url end as avatar_url
    from mutual_ids i join public.profiles p on p.id = i.id
  ),
  shown_achievements as (
    select u.achievement_id, u.unlocked_at
    from public.user_achievements u
    join public.achievement_definitions d on d.id = u.achievement_id
    where u.user_id = friend and u.visibility = 'friends' and not d.health_derived
  ),
  shown_goals as (
    select g.id, g.title, g.cadence, g.target_value, g.start_date, z.zone,
      (select array_agg(sc.name order by sc.name)
       from public.goal_circle_shares s join shared_circles sc on sc.id = s.circle_id
       where s.goal_id = g.id) as circle_names
    from public.goals g
    cross join lateral (
      select case when coalesce(init_authorization.valid_time_zone(g.schedule ->> 'timeZoneIdentifier'), false)
                  then g.schedule ->> 'timeZoneIdentifier' else 'UTC' end as zone
    ) z
    where g.owner_id = friend
      and g.visibility in ('circles', 'public')
      and not g.is_archived
      and exists (
        select 1 from public.goal_circle_shares s join shared_circles sc on sc.id = s.circle_id where s.goal_id = g.id
      )
      and not (g.tracking = 'automatic_when_authorized' and (g.tracking_source is null or g.tracking_source like 'healthkit.%'))
  ),
  goal_periods as (
    select sg.*, (now() at time zone sg.zone)::date as today,
      case sg.cadence
        when 'daily' then date_trunc('day', now(), sg.zone)
        when 'weekly' then date_trunc('week', now(), sg.zone)
        when 'monthly' then date_trunc('month', now(), sg.zone)
        else sg.start_date
      end as period_start
    from shown_goals sg
  ),
  goal_progress as (
    select gp.*,
      coalesce((select sum(e.value) from public.progress_entries e
                where e.goal_id = gp.id and e.source <> 'health_kit'
                  and e.recorded_at >= greatest(gp.period_start, gp.start_date) and e.recorded_at <= now()), 0) as amount,
      -- The owner's own record of this period being done (CommitmentPeriod.key). A week may start on Monday or Sunday
      -- on the owner's device, so either key for the week containing today counts.
      exists (
        select 1 from public.goal_period_completions c
        where c.goal_id = gp.id and c.period_key = any (case gp.cadence
          when 'daily' then array['d:' || to_char(gp.today, 'YYYY-MM-DD')]
          when 'weekly' then array[
            'w:' || to_char(date_trunc('week', gp.today)::date, 'YYYY-MM-DD'),
            'w:' || to_char(gp.today - extract(dow from gp.today)::int, 'YYYY-MM-DD')]
          when 'monthly' then array['m:' || to_char(gp.today, 'YYYY-MM')]
          else array['whole'] end)
      ) as recorded_done
    from goal_periods gp
  )
  select jsonb_build_object(
    'sharedCircleCount', (select count(*) from shared_circles),
    'sharedCircles', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by lower(x.name))
                               from (select * from shared_circles order by lower(name) limit 3) x), '[]'::jsonb),
    'sharedChallengeCount', (select count(*) from shared_challenges),
    'sharedChallenges', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title, 'isCommitment', x.is_commitment)
                                   order by lower(x.title))
                                  from (select * from shared_challenges order by lower(title) limit 3) x), '[]'::jsonb),
    'mutualFriendCount', (select count(*) from mutual),
    'mutualFriends', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'handle', x.handle, 'displayName', x.display_name,
                                 'avatarURL', x.avatar_url) order by lower(x.display_name))
                               from (select * from mutual order by lower(display_name) limit 3) x), '[]'::jsonb),
    'achievements', coalesce((select jsonb_agg(jsonb_build_object('achievementID', a.achievement_id, 'visibility', 'friends',
                                'unlockedAt', to_char(a.unlocked_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))
                                order by a.unlocked_at desc)
                              from shown_achievements a), '[]'::jsonb),
    'sharedGoals', coalesce((select jsonb_agg(jsonb_build_object(
                               'id', gp.id, 'title', gp.title, 'circleNames', to_jsonb(gp.circle_names),
                               'period', case gp.cadence when 'daily' then 'day' when 'weekly' then 'week'
                                                         when 'monthly' then 'month' else 'total' end,
                               'fraction', case when gp.recorded_done then 1 else least(gp.amount / gp.target_value, 1) end,
                               'isComplete', gp.recorded_done or gp.amount >= gp.target_value) order by lower(gp.title))
                             from goal_progress gp), '[]'::jsonb)
  ) into result;
  return result;
end;
$$;
revoke execute on function public.friend_profile_details(uuid) from public, anon;
grant execute on function public.friend_profile_details(uuid) to authenticated;

comment on function public.friend_profile_details(uuid) is
  'An accepted friend''s profile details for the caller: shared circles, running challenges, mutual friends, '
  'friends-visible achievements and goals shared with a circle both are in. Null for anyone else and across a block.';
