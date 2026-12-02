-- Migration 0028 (review fixes, A6): the legacy challenge list never returns group commitments (a commitment has a start day), so a
-- commitment invitation is drawn once, by the commitment card, and a legacy challenge still is listed.
-- Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a9000000-0000-4000-8000-00000000000a'), -- owner
  ('b9000000-0000-4000-8000-00000000000b'); -- member, invited
insert into public.circles (id, owner_id, name, visibility)
  values ('f9000000-0000-4000-8000-000000000001', 'a9000000-0000-4000-8000-00000000000a', 'Legacy list circle', 'private');
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
insert into public.circle_members (circle_id, user_id, role)
  values ('f9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-00000000000b', 'member');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a9000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not public.create_group_commitment('c9a00000-0000-4000-8000-000000000001', 'Steps together', '', 'together', 'healthkit.steps', '{}', '{fitness}',
      'f9000000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'could not create the commitment';
  end if;
  if not exists (select 1 from public.list_group_commitments(null) where id = 'c9a00000-0000-4000-8000-000000000001') then
    raise exception 'the commitment reader lost the commitment';
  end if;
  if exists (select 1 from public.list_group_challenges() where id = 'c9a00000-0000-4000-8000-000000000001') then
    raise exception 'the legacy list returned a commitment for its creator';
  end if;
  perform set_config('request.jwt.claim.sub', 'b9000000-0000-4000-8000-00000000000b', true);
  if not exists (select 1 from public.list_my_commitment_invitations() where id = 'c9a00000-0000-4000-8000-000000000001') then
    raise exception 'the invited member has no commitment invitation';
  end if;
  if exists (select 1 from public.list_group_challenges() where id = 'c9a00000-0000-4000-8000-000000000001') then
    raise exception 'the legacy list returned a commitment invitation (drawn twice on Today)';
  end if;
end;
$$;

reset role;
rollback;
\echo 'legacy_challenge_list: all checks passed'
