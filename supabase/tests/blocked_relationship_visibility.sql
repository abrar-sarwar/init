-- Run with psql -X -v ON_ERROR_STOP=1 against a disposable local database
-- after applying all migrations. A failed assertion raises an error.
begin;

insert into auth.users (id) values
  ('a0000000-0001-4000-8000-000000000001'),
  ('b0000000-0002-4000-8000-000000000002'),
  ('c0000000-0003-4000-8000-000000000003');

insert into public.circles (id, owner_id, name, visibility) values
  ('d0000000-0000-4000-8000-000000000001', 'c0000000-0003-4000-8000-000000000003', 'Shared circle', 'private'),
  ('d0000000-0000-4000-8000-000000000002', 'a0000000-0001-4000-8000-000000000001', 'Request circle', 'request_only');

-- The owner must admit members, even when a fixture is seeded by the database runner.
select set_config('request.jwt.claim.sub', 'c0000000-0003-4000-8000-000000000003', true);
insert into public.circle_members (circle_id, user_id) values
  ('d0000000-0000-4000-8000-000000000001', 'a0000000-0001-4000-8000-000000000001'),
  ('d0000000-0000-4000-8000-000000000001', 'b0000000-0002-4000-8000-000000000002');

select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-000000000001', true);
insert into public.circle_members (circle_id, user_id) values
  ('d0000000-0000-4000-8000-000000000002', 'c0000000-0003-4000-8000-000000000003');

insert into public.circle_join_requests (circle_id, user_id)
values ('d0000000-0000-4000-8000-000000000002', 'b0000000-0002-4000-8000-000000000002');

insert into public.goals (id, owner_id, title, category, metric_kind, target_value, cadence, visibility) values
  ('e0000000-0000-4000-8000-000000000001', 'a0000000-0001-4000-8000-000000000001', 'Read', 'reading', 'completion', 1, 'daily', 'circles'),
  ('e0000000-0000-4000-8000-000000000002', 'b0000000-0002-4000-8000-000000000002', 'Read', 'reading', 'completion', 1, 'daily', 'public');

insert into public.goal_circle_shares (goal_id, circle_id)
values ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001');

insert into public.progress_entries (goal_id, owner_id, value)
select id, owner_id, 1 from public.goals where id in (
  'e0000000-0000-4000-8000-000000000001', 'e0000000-0000-4000-8000-000000000002'
);

insert into public.progress_entries (goal_id, owner_id, value, source)
values ('e0000000-0000-4000-8000-000000000001', 'a0000000-0001-4000-8000-000000000001', 250, 'health_kit');

create function pg_temp.check_visibility(viewer uuid, peer uuid, visible boolean)
returns void language plpgsql as $$
declare
  shared_circle constant uuid := 'd0000000-0000-4000-8000-000000000001';
begin
  perform set_config('request.jwt.claim.sub', viewer::text, true);
  if exists (select from public.circle_members where circle_id = shared_circle and user_id = peer) <> visible
    or exists (select from public.circle_pod(shared_circle) where user_id = peer) <> visible
    or exists (select from public.public_profiles where id = peer) <> visible
    or exists (select from public.goals where owner_id = peer) <> visible
    or exists (select from public.progress_entries where owner_id = peer) <> visible then
    raise exception 'Unexpected peer visibility for viewer % (expected %)', viewer, visible;
  end if;
  if exists (select from public.profiles where id = peer) then
    raise exception 'Viewer can read the owner-only profile';
  end if;
end;
$$;

set local role authenticated;
select pg_temp.check_visibility('a0000000-0001-4000-8000-000000000001', 'b0000000-0002-4000-8000-000000000002', true);
select pg_temp.check_visibility('b0000000-0002-4000-8000-000000000002', 'a0000000-0001-4000-8000-000000000001', true);

do $$
begin
  if exists (select from public.progress_entries where source = 'health_kit') then
    raise exception 'Sharing a goal leaked HealthKit entries to a fellow member';
  end if;
  perform set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-000000000001', true);
  if not exists (select from public.progress_entries where source = 'health_kit') then
    raise exception 'A goal owner lost access to their HealthKit entries';
  end if;
  perform set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-000000000002', true);
end;
$$;

insert into public.user_blocks (blocker_id, blocked_id) values
  ('b0000000-0002-4000-8000-000000000002', 'a0000000-0001-4000-8000-000000000001');
select pg_temp.check_visibility('b0000000-0002-4000-8000-000000000002', 'a0000000-0001-4000-8000-000000000001', false);
select pg_temp.check_visibility('a0000000-0001-4000-8000-000000000001', 'b0000000-0002-4000-8000-000000000002', false);

do $$
begin
  if not exists (select from public.circle_join_requests where user_id = 'b0000000-0002-4000-8000-000000000002') then
    raise exception 'The circle owner lost access to a blocked pending request';
  end if;
  if exists (select from public.user_blocks) then
    raise exception 'The blocked user can read the incoming block';
  end if;
  if has_schema_privilege('init_authorization', 'USAGE')
     or has_function_privilege('public.is_blocked_with(uuid)', 'EXECUTE') then
    raise exception 'An API role can call a block predicate directly';
  end if;
end;
$$;

insert into public.user_blocks (blocker_id, blocked_id) values
  ('a0000000-0001-4000-8000-000000000001', 'b0000000-0002-4000-8000-000000000002');
select set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-000000000002', true);
delete from public.user_blocks where blocker_id = auth.uid();
select pg_temp.check_visibility('b0000000-0002-4000-8000-000000000002', 'a0000000-0001-4000-8000-000000000001', false);
select pg_temp.check_visibility('a0000000-0001-4000-8000-000000000001', 'b0000000-0002-4000-8000-000000000002', false);

select set_config('request.jwt.claim.sub', 'c0000000-0003-4000-8000-000000000003', true);
do $$
begin
  if exists (select from public.circle_join_requests where user_id = 'b0000000-0002-4000-8000-000000000002') then
    raise exception 'An ordinary member can read another user''s request';
  end if;
  update public.circle_join_requests set status = 'declined'
  where user_id = 'b0000000-0002-4000-8000-000000000002';
  if found then
    raise exception 'An ordinary member can decide another user''s request';
  end if;
end;
$$;

insert into public.user_blocks (blocker_id, blocked_id)
values ('c0000000-0003-4000-8000-000000000003', 'a0000000-0001-4000-8000-000000000001');
do $$
begin
  if not exists (
    select from public.circle_members
    where circle_id = 'd0000000-0000-4000-8000-000000000001'
      and user_id = 'a0000000-0001-4000-8000-000000000001'
  ) then
    raise exception 'The shared circle owner lost the member management row';
  end if;
  if exists (select from public.public_profiles where id = 'a0000000-0001-4000-8000-000000000001')
    or exists (
      select from public.circle_pod('d0000000-0000-4000-8000-000000000001')
      where user_id = 'a0000000-0001-4000-8000-000000000001'
    )
    or exists (select from public.progress_entries where owner_id = 'a0000000-0001-4000-8000-000000000001') then
    raise exception 'The member management exception leaked unrelated profile, pod, or progress data';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-000000000001', true);
do $$
begin
  update public.circle_join_requests set status = 'approved'
  where circle_id = 'd0000000-0000-4000-8000-000000000002'
    and user_id = 'b0000000-0002-4000-8000-000000000002';
  if not found then
    raise exception 'The circle owner could not decide a blocked request';
  end if;
end;
$$;

-- Start from an authorized membership so a block cannot mask a revocation failure.
delete from public.user_blocks where blocker_id = auth.uid();
select set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-000000000002', true);
select pg_temp.check_visibility('b0000000-0002-4000-8000-000000000002', 'a0000000-0001-4000-8000-000000000001', true);

delete from public.circle_members
where circle_id = 'd0000000-0000-4000-8000-000000000001' and user_id = auth.uid();

do $$
begin
  if exists (select from public.circles where id = 'd0000000-0000-4000-8000-000000000001')
    or exists (select from public.circle_members where circle_id = 'd0000000-0000-4000-8000-000000000001')
    or exists (select from public.circle_pod('d0000000-0000-4000-8000-000000000001'))
    or exists (select from public.goal_circle_shares where goal_id = 'e0000000-0000-4000-8000-000000000001')
    or exists (select from public.goals where id = 'e0000000-0000-4000-8000-000000000001')
    or exists (select from public.progress_entries where goal_id = 'e0000000-0000-4000-8000-000000000001') then
    raise exception 'Former member retained access to private circle data';
  end if;
end;
$$;

rollback;
