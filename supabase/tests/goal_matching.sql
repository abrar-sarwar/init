-- Goal matching and focus: who can see a discoverable signal, what a sensitive one may carry, and that everything personal
-- is private and goes when the account does. Run via scripts/db-test.sh after all migrations.
begin; -- first, so the helper functions below are rolled back with everything else


create or replace function public._t(label text, uid uuid, stmt text, expect text)
returns void language plpgsql as $$
declare n int := 0; failed boolean := false;
begin
  perform set_config('request.jwt.claim.sub', coalesce(uid::text, ''), true);
  set local role authenticated;
  begin
    execute stmt;
    get diagnostics n = row_count;
  exception when others then
    failed := true;
  end;
  reset role;
  if expect = 'ok' and (failed or n < 1) then raise exception 'FAIL [%] expected success, got % rows, error=%', label, n, failed; end if;
  if expect = 'denied' and (not failed and n > 0) then raise exception 'FAIL [%] expected denial but % rows', label, n; end if;
  raise notice 'pass: %', label;
end $$;

create or replace function public._count(uid uuid, stmt text) returns int language plpgsql as $$
declare n int;
begin
  perform set_config('request.jwt.claim.sub', uid::text, true);
  set local role authenticated;
  execute stmt into n;
  reset role;
  return n;
end $$;


insert into auth.users (id) values
  ('a1111111-0000-4000-8000-000000000001'), -- alex
  ('a2222222-0000-4000-8000-000000000002'), -- sam, alex's friend
  ('a3333333-0000-4000-8000-000000000003'), -- jo, shares a circle with alex
  ('a4444444-0000-4000-8000-000000000004'), -- stranger
  ('a5555555-0000-4000-8000-000000000005'); -- blocked by alex

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a1111111-0000-4000-8000-000000000001', 'a2222222-0000-4000-8000-000000000002', now()),
  ('a1111111-0000-4000-8000-000000000001', 'a5555555-0000-4000-8000-000000000005', now());
insert into public.circles (id, owner_id, name, visibility) values
  ('c1111111-0000-4000-8000-000000000001', 'a1111111-0000-4000-8000-000000000001', 'Crew', 'private');
select set_config('request.jwt.claim.sub', 'a1111111-0000-4000-8000-000000000001', true);
insert into public.circle_members (circle_id, user_id, role)
  select 'c1111111-0000-4000-8000-000000000001', 'a3333333-0000-4000-8000-000000000003', 'member' where false;
reset role;
-- Circle membership for jo, as the owner would admit them (seeded directly as the database runner).
alter table public.circle_members disable trigger user;
insert into public.circle_members (circle_id, user_id, role) values
  ('c1111111-0000-4000-8000-000000000001', 'a3333333-0000-4000-8000-000000000003', 'member')
  on conflict do nothing;
alter table public.circle_members enable trigger user;
insert into public.user_blocks (blocker_id, blocked_id) values ('a1111111-0000-4000-8000-000000000001', 'a5555555-0000-4000-8000-000000000005');

-- Everyone publishes a running signal about their own goal.
select public._t('people publish their own signals', 'a2222222-0000-4000-8000-000000000002',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, concepts, measure, weekly_amount, sessions_per_week)
     values ('a2222222-0000-4000-8000-000000000002', gen_random_uuid(), 'fitness', '{running}', 'completion', 3, 3)$q$, 'ok');
select public._t('a person cannot publish as someone else', 'a4444444-0000-4000-8000-000000000004',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, concepts) values ('a2222222-0000-4000-8000-000000000002', gen_random_uuid(), 'fitness', '{running}')$q$, 'denied');
select public._t('jo publishes', 'a3333333-0000-4000-8000-000000000003',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, concepts) values ('a3333333-0000-4000-8000-000000000003', gen_random_uuid(), 'study', '{studying}')$q$, 'ok');
select public._t('a stranger publishes', 'a4444444-0000-4000-8000-000000000004',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, concepts) values ('a4444444-0000-4000-8000-000000000004', gen_random_uuid(), 'fitness', '{running}')$q$, 'ok');
select public._t('the blocked person publishes', 'a5555555-0000-4000-8000-000000000005',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, concepts) values ('a5555555-0000-4000-8000-000000000005', gen_random_uuid(), 'fitness', '{running}')$q$, 'ok');

do $$ declare n int; begin
  n := public._count('a1111111-0000-4000-8000-000000000001', 'select count(*) from public.goal_signals');
  -- Alex sees: sam (friend) and jo (circle-mate). Not the stranger, not the person they blocked.
  if n <> 2 then raise exception 'FAIL alex should see exactly a friend and a circle-mate, saw %', n; end if;
  raise notice 'pass: friends and circle-mates see signals; strangers and blocked people do not';
  n := public._count('a4444444-0000-4000-8000-000000000004', 'select count(*) from public.goal_signals where owner_id <> ''a4444444-0000-4000-8000-000000000004''');
  if n <> 0 then raise exception 'FAIL a stranger saw %', n; end if;
  raise notice 'pass: a stranger sees nobody else''s signals';
  n := public._count('a5555555-0000-4000-8000-000000000005', 'select count(*) from public.goal_signals where owner_id = ''a1111111-0000-4000-8000-000000000001''');
  if n <> 0 then raise exception 'FAIL blocked person saw %', n; end if;
  raise notice 'pass: blocked people see nothing of the blocker';
end $$;

-- The RPC returns what the caller may see, with how close each person is.
do $$ declare friend_flag boolean; mate_circles int; total int; begin
  perform set_config('request.jwt.claim.sub', 'a1111111-0000-4000-8000-000000000001', true);
  set local role authenticated;
  select count(*) into total from public.discoverable_goal_signals();
  select is_friend into friend_flag from public.discoverable_goal_signals() where owner_id = 'a2222222-0000-4000-8000-000000000002' limit 1;
  select coalesce(max(cardinality(shared_circles)), 0) into mate_circles from public.discoverable_goal_signals() where owner_id = 'a3333333-0000-4000-8000-000000000003';
  reset role;
  if total <> 2 then raise exception 'FAIL the RPC returned % signals for alex, expected 2', total; end if;
  if friend_flag is not true then raise exception 'FAIL sam is alex''s friend'; end if;
  if mate_circles <> 1 then raise exception 'FAIL jo shares one circle with alex, got %', mate_circles; end if;
  raise notice 'pass: the RPC returns friends and circle-mates with how close they are, and nobody else';
end $$;
do $$ declare n int; begin
  perform set_config('request.jwt.claim.sub', 'a4444444-0000-4000-8000-000000000004', true);
  set local role authenticated;
  select count(*) into n from public.discoverable_goal_signals();
  reset role;
  if n <> 0 then raise exception 'FAIL a stranger got % signals from the RPC', n; end if;
  raise notice 'pass: a stranger gets nothing from the RPC';
end $$;

select public._t('others cannot change a signal', 'a1111111-0000-4000-8000-000000000001',
  $q$update public.goal_signals set concepts = '{gym}' where owner_id = 'a2222222-0000-4000-8000-000000000002'$q$, 'denied');
select public._t('others cannot withdraw a signal', 'a1111111-0000-4000-8000-000000000001',
  $q$delete from public.goal_signals where owner_id = 'a2222222-0000-4000-8000-000000000002'$q$, 'denied');
select public._t('the owner changes their own', 'a2222222-0000-4000-8000-000000000002',
  $q$update public.goal_signals set concepts = '{running,cycling}' where owner_id = 'a2222222-0000-4000-8000-000000000002'$q$, 'ok');

-- Shape rules
select public._t('a sensitive signal cannot carry amounts', 'a2222222-0000-4000-8000-000000000002',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, is_sensitive, measure, weekly_amount) values ('a2222222-0000-4000-8000-000000000002', gen_random_uuid(), 'fitness', true, 'quantity', 10)$q$, 'denied');
select public._t('a sensitive signal with only an area is fine', 'a2222222-0000-4000-8000-000000000002',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, is_sensitive) values ('a2222222-0000-4000-8000-000000000002', gen_random_uuid(), 'mindfulness', true)$q$, 'ok');
select public._t('free text cannot be stored as a concept', 'a2222222-0000-4000-8000-000000000002',
  $q$insert into public.goal_signals (owner_id, goal_id, domain, concepts) values ('a2222222-0000-4000-8000-000000000002', gen_random_uuid(), 'fitness', '{my private recovery goal}')$q$, 'denied');
select public._t('one signal per goal', 'a2222222-0000-4000-8000-000000000002',
  $q$insert into public.goal_signals (owner_id, goal_id, domain) select owner_id, goal_id, domain from public.goal_signals where owner_id = 'a2222222-0000-4000-8000-000000000002' limit 1$q$, 'denied');

-- Dismissals and focus records are private
select public._t('dismissals are the person''s own', 'a1111111-0000-4000-8000-000000000001',
  $q$insert into public.match_dismissals (user_id, match_key, dismissed_until) values ('a1111111-0000-4000-8000-000000000001', 'match|x|y', now() + interval '30 days')$q$, 'ok');
do $$ declare n int; begin
  n := public._count('a2222222-0000-4000-8000-000000000002', 'select count(*) from public.match_dismissals');
  if n <> 0 then raise exception 'FAIL someone else read dismissals'; end if;
  raise notice 'pass: dismissals are private';
end $$;
select public._t('a focus record is saved once by its owner', 'a1111111-0000-4000-8000-000000000001',
  $q$insert into public.focus_session_records (id, owner_id, kind, started_at, ended_at, focused_seconds, environment)
     values ('f0000000-0000-4000-8000-000000000001', 'a1111111-0000-4000-8000-000000000001', 'quick', now() - interval '30 minutes', now(), 1500, 'cozyStudy')$q$, 'ok');
select public._t('saving the same session again is refused as a duplicate, not stored twice', 'a1111111-0000-4000-8000-000000000001',
  $q$insert into public.focus_session_records (id, owner_id, kind, started_at, ended_at, focused_seconds, environment)
     values ('f0000000-0000-4000-8000-000000000001', 'a1111111-0000-4000-8000-000000000001', 'quick', now() - interval '30 minutes', now(), 1500, 'cozyStudy')$q$, 'denied');
select public._t('shared time cannot exceed focused time', 'a1111111-0000-4000-8000-000000000001',
  $q$insert into public.focus_session_records (id, owner_id, kind, started_at, ended_at, focused_seconds, together_seconds, environment)
     values (gen_random_uuid(), 'a1111111-0000-4000-8000-000000000001', 'shared', now() - interval '30 minutes', now(), 600, 900, 'cozyStudy')$q$, 'denied');
do $$ declare n int; begin
  n := public._count('a2222222-0000-4000-8000-000000000002', 'select count(*) from public.focus_session_records');
  if n <> 0 then raise exception 'FAIL a friend read focus records'; end if;
  raise notice 'pass: focus records are private, even from friends';
end $$;
select public._t('nobody can edit someone else''s focus record', 'a2222222-0000-4000-8000-000000000002',
  $q$update public.focus_session_records set focused_seconds = 99999 where id = 'f0000000-0000-4000-8000-000000000001'$q$, 'denied');

-- Anonymous users get nothing
do $$ declare n int; begin
  set local role anon;
  begin
    perform 1 from public.goal_signals limit 1;
    n := 1;
  exception when insufficient_privilege then n := 0;
  end;
  reset role;
  if n <> 0 then raise exception 'FAIL anon could read signals'; end if;
  raise notice 'pass: anonymous users cannot read signals';
end $$;

-- Account deletion removes everything of theirs
delete from auth.users where id = 'a2222222-0000-4000-8000-000000000002';
do $$ begin
  if exists (select 1 from public.goal_signals where owner_id = 'a2222222-0000-4000-8000-000000000002') then
    raise exception 'FAIL signals survived account deletion';
  end if;
  raise notice 'pass: deleting the account removes their signals';
end $$;

-- The focus achievements exist and are not health-derived
do $$ begin
  if (select count(*) from public.achievement_definitions where id in ('focus-five-hours','deep-work','focus-days','academic-comeback','focus-together','study-buddies','locked-in-together','whole-pod','library-legends')) <> 9 then
    raise exception 'FAIL focus achievements are not all seeded';
  end if;
  if exists (select 1 from public.achievement_definitions where id in ('deep-work','focus-together') and health_derived) then
    raise exception 'FAIL focus achievements must not be health-derived';
  end if;
  raise notice 'pass: the nine focus achievements are seeded';
end $$;

drop function public._t(text, uuid, text, text);
drop function public._count(uuid, text);
rollback;
