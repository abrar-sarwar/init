-- Keep the policy helper outside the API schema. Policies and views resolve the
-- function at creation time, so API roles need EXECUTE without schema USAGE.
create schema init_authorization;
revoke all on schema init_authorization from public, anon, authenticated;

create function init_authorization.is_blocked_with(other_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select public.is_blocked_with(other_user_id); $$;
revoke execute on function init_authorization.is_blocked_with(uuid) from public, anon, authenticated;
grant execute on function init_authorization.is_blocked_with(uuid) to authenticated;

alter policy "circle_members: members read membership of own circles"
  on public.circle_members
  using (
    user_id = (select auth.uid())
    or public.is_circle_admin(circle_id)
    or (public.is_circle_member(circle_id) and not init_authorization.is_blocked_with(user_id))
  );

-- Moderators retain roster access for member management. The profile projection
-- and circle_pod have no moderation exception.
create or replace view public.public_profiles as
  select p.id, p.handle, p.display_name, p.bio, p.avatar_url, p.banner_url
  from public.profiles p
  where not init_authorization.is_blocked_with(p.id);

create or replace function public.is_goal_shared_with_me(target_goal_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.goal_circle_shares s
    join public.goals g on g.id = s.goal_id
    join public.circle_members m on m.circle_id = s.circle_id
    where s.goal_id = target_goal_id
      and g.visibility = 'circles'
      and m.user_id = (select auth.uid())
      and not init_authorization.is_blocked_with(g.owner_id)
  );
$$;

create or replace function public.can_view_goal(target_goal_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.goals g
    where g.id = target_goal_id
      and (
        g.owner_id = (select auth.uid())
        or (
          not init_authorization.is_blocked_with(g.owner_id)
          and (g.visibility = 'public' or (g.visibility = 'circles' and public.is_goal_shared_with_me(g.id)))
        )
      )
  );
$$;

alter policy "goals: owner, shared circle members, or public"
  on public.goals
  using (
    owner_id = (select auth.uid())
    or (
      not init_authorization.is_blocked_with(owner_id)
      and (visibility = 'public' or (visibility = 'circles' and public.is_goal_shared_with_me(id)))
    )
  );
