-- 0035_friend_profile_details.sql
-- A friend's profile: their banner photo and Milo, what you share with them, the achievements they show their friends
-- and the goals they shared with a circle you are both in. Additive (create or replace, one new function); NOT applied
-- to any database, local or hosted. supabase/tests/friend_profile_details.sql checks each rule.
--
-- Who sees what:
-- * Nothing new reaches anyone who is not an accepted friend. `public_profiles` is unchanged; a pending request, a
--   stranger and a search result still carry only name, handle, bio and picture (plus what 0024 already allowed).
-- * Nothing at all crosses a block, in either direction (`init_authorization.is_blocked_with`).
-- * Milo: only when the owner allows it (`profiles.shows_milo_to_others`); otherwise neither the look nor that one exists.
-- * Achievements: only unlocks the owner set to 'friends', never a health-derived one.
-- * Goals: only goals that are not private, not archived and shared (`goal_circle_shares`) with a circle both people
--   are members of, never one filled in from Health. A private goal is not returned in any form: no title, no count,
--   no progress. Progress counts no Health entry. Periods are UTC days, ISO weeks and months.
-- * Group challenges: only ones both are in right now (joined or paused, not left), still running, and where the friend
--   did not ask to be shown without a name.
-- * Mutual friends: the viewer's own accepted friends who are also the friend's, minus anyone blocked with the viewer.
-- * Never: email, health data, location, private goals or anything about non-mutual friends.

-- 1. Friends carry their banner photo and Milo once the friendship is accepted ---------------------------------------------
-- Columns are only appended to the person object; older apps ignore them.
create or replace function public.list_friend_connections()
returns table (person jsonb, status text)
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('id', p.id, 'handle', p.handle, 'displayName', p.display_name, 'bio', p.bio, 'avatarURL', p.avatar_url,
      'equippedFrameID', case when f.accepted_at is not null then p.equipped_frame_id end,
      'equippedBannerID', case when f.accepted_at is not null then p.equipped_banner_id end,
      'bannerURL', case when f.accepted_at is not null then p.banner_url end,
      'showsMilo', f.accepted_at is not null and coalesce(o.shows_milo_to_others, false),
      'miloAppearance', case when f.accepted_at is not null and coalesce(o.shows_milo_to_others, false) then o.milo_appearance end),
    case when f.accepted_at is not null then 'friends'
         when f.requester_id = (select auth.uid()) then 'outgoing' else 'incoming' end
  from public.friendships f
  join public.public_profiles p on p.id = case when f.requester_id = (select auth.uid()) then f.recipient_id else f.requester_id end
  join public.profiles o on o.id = p.id
  where (select auth.uid()) in (f.requester_id, f.recipient_id)
  order by lower(p.handle);
$$;

-- 2. Accepted friendship, as a predicate on the caller ----------------------------------------------------------------------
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

-- 3. The profile details --------------------------------------------------------------------------------------------------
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
  ),
  mutual as (
    select p.id, p.handle, p.display_name, p.avatar_url
    from public.public_profiles p
    where p.id not in (me, friend)
      and init_authorization.is_accepted_friend(p.id)
      and exists (
        select 1 from public.friendships f
        where f.accepted_at is not null
          and ((f.requester_id = friend and f.recipient_id = p.id) or (f.recipient_id = friend and f.requester_id = p.id))
      )
  ),
  shown_achievements as (
    select u.achievement_id, u.unlocked_at
    from public.user_achievements u
    join public.achievement_definitions d on d.id = u.achievement_id
    where u.user_id = friend and u.visibility = 'friends' and not d.health_derived
  ),
  shown_goals as (
    select g.id, g.title, g.cadence, g.target_value, g.start_date,
      case g.cadence
        when 'daily' then date_trunc('day', now(), 'UTC')
        when 'weekly' then date_trunc('week', now(), 'UTC')
        when 'monthly' then date_trunc('month', now(), 'UTC')
        else g.start_date
      end as period_start,
      (select array_agg(sc.name order by sc.name)
       from public.goal_circle_shares s join shared_circles sc on sc.id = s.circle_id
       where s.goal_id = g.id) as circle_names
    from public.goals g
    where g.owner_id = friend
      and g.visibility in ('circles', 'public')
      and not g.is_archived
      and exists (
        select 1 from public.goal_circle_shares s join shared_circles sc on sc.id = s.circle_id where s.goal_id = g.id
      )
      and not (g.tracking = 'automatic_when_authorized' and (g.tracking_source is null or g.tracking_source like 'healthkit.%'))
  ),
  goal_progress as (
    select sg.*,
      coalesce((select sum(e.value) from public.progress_entries e
                where e.goal_id = sg.id and e.source <> 'health_kit'
                  and e.recorded_at >= greatest(sg.period_start, sg.start_date) and e.recorded_at <= now()), 0) as amount
    from shown_goals sg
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
                               'fraction', least(gp.amount / gp.target_value, 1),
                               'isComplete', gp.amount >= gp.target_value) order by lower(gp.title))
                             from goal_progress gp), '[]'::jsonb)
  ) into result;
  return result;
end;
$$;
revoke execute on function public.friend_profile_details(uuid) from public, anon;
grant execute on function public.friend_profile_details(uuid) to authenticated;

comment on function public.friend_profile_details(uuid) is
  'An accepted friend''s profile details for the caller: shared circles, challenges, mutual friends, friends-visible '
  'achievements and goals shared with a circle both are in. Null for anyone else and across a block.';
