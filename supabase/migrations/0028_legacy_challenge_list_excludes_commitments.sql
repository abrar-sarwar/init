-- 0028_legacy_challenge_list_excludes_commitments.sql
-- Found by the end-to-end flow (docs/E2E_FLOW_VERIFICATION.md): `list_group_challenges` (0012) returns every
-- group_challenges row the caller can see, and since 0016 a group COMMITMENT is a group_challenges row with a start day.
-- The app therefore drew every commitment invitation twice on Today: once as the legacy "Challenge invitation" card
-- (whose Join answers with different semantics) and once as the real commitment card. Commitments have their own
-- readers (`list_group_commitments`, `list_my_commitment_invitations`); the legacy list is for legacy challenges only
-- (`start_day is null`), as 0016 already says for the reverse direction. Additive: same columns, same order, fewer rows.
-- Not applied to any hosted database.
create or replace function public.list_group_challenges()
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
  where c.start_day is null
    and init_authorization.can_see_challenge(c.id)
  order by c.ends_at;
$$;
