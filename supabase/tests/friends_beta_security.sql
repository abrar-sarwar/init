-- Friends beta security (migration 0042): nobody is put into a circle without their consent, every legitimate way in
-- still works, and sensor/place progress stays with its owner. Every check runs as the `authenticated` role with the
-- given user as JWT subject. Run on a disposable local database only; everything rolls back.
begin;

create or replace function public._as(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(uid::text, ''), true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create or replace function public._ok(cond boolean, label text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL: %', label; end if;
  raise notice 'pass: %', label;
end $$;

create or replace function public._err(stmt text) returns text language plpgsql as $$
begin execute stmt; return null; exception when others then return sqlerrm; end $$;

create or replace function public._u(n integer) returns uuid language sql immutable as
  $$ select (lpad(n::text, 8, '0') || '-0b00-4000-8000-000000000042')::uuid $$;
create or replace function public._c(n integer) returns uuid language sql immutable as
  $$ select (lpad(n::text, 8, '0') || '-0c00-4000-8000-000000000042')::uuid $$;

-- 1 Owner, 2 Bea, 3 Cam, 4 Dee, 5 Eve, 6 Fay
insert into auth.users (id) select public._u(g) from generate_series(1, 6) g;

-- 1. Owner creates circles; the owner row still comes from the trigger -------------------------------------------------
do $$
begin
  perform public._as(public._u(1));
  insert into public.circles (id, owner_id, name, visibility) values
    (public._c(1), public._u(1), 'Private crew', 'private'),
    (public._c(2), public._u(1), 'Open crew', 'public'),
    (public._c(3), public._u(1), 'Ask crew', 'request_only'),
    (public._c(4), public._u(1), 'Code crew', 'invite_only');
  perform public._ok((select count(*) from public.circle_members where user_id = public._u(1) and role = 'owner') = 4,
    'creating a circle still makes the creator its owner member');
  reset role;
end $$;

-- 2. The owner cannot write a membership row for someone else --------------------------------------------------------
do $$
declare e text;
begin
  perform public._as(public._u(1));
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(1), public._u(2), 'member'));
  perform public._ok(e is not null, 'owner cannot add another user as member to a private circle');
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(1), public._u(2), 'admin'));
  perform public._ok(e is not null, 'owner cannot add another user as admin');
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(2), public._u(2), 'member'));
  perform public._ok(e is not null, 'owner cannot add another user to a public circle either');
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(1), public._u(2), 'owner'));
  perform public._ok(e is not null, 'nobody inserts an owner row');
  reset role;
  perform public._ok((select count(*) from public.circle_members where user_id = public._u(2)) = 0, 'Bea is in no circle');
end $$;

-- 3. Legitimate ways in still work -----------------------------------------------------------------------------------
do $$
declare code text; got uuid; e text;
begin
  -- join_public_circle
  perform public._as(public._u(2));
  perform public.join_public_circle(public._c(2));
  perform public._ok((select role from public.circle_members where circle_id = public._c(2) and user_id = public._u(2)) = 'member',
    'join_public_circle admits the caller');
  reset role;

  -- redeem_circle_invite
  select i.code into code from public.circle_invites i where i.circle_id = public._c(4);
  perform public._as(public._u(3));
  got := public.redeem_circle_invite(code);
  perform public._ok(got = public._c(4), 'redeeming an invite code admits the caller');
  reset role;

  -- request_to_join_circle + resolve_circle_request
  perform public._as(public._u(4));
  perform public.request_to_join_circle(public._c(3));
  perform public._as(public._u(1));
  perform public.resolve_circle_request(public._c(3), public._u(4), true);
  reset role;
  perform public._ok((select role from public.circle_members where circle_id = public._c(3) and user_id = public._u(4)) = 'member',
    'approving a join request admits the applicant');

  -- Legacy 0001 path: the owner approves on the table, the requester inserts their own row.
  perform public._as(public._u(5));
  perform public.request_to_join_circle(public._c(3));
  perform public._as(public._u(1));
  update public.circle_join_requests set status = 'approved' where circle_id = public._c(3) and user_id = public._u(5);
  -- ...and the owner still cannot use that approval to write the row for Eve.
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(3), public._u(5), 'member'));
  perform public._ok(e is not null, 'owner cannot write the row even for an approved applicant');
  perform public._as(public._u(5));
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(3), public._u(5), 'admin'));
  perform public._ok(e is not null, 'an approved applicant cannot join as admin');
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(3), public._u(5), 'member'));
  perform public._ok(e is null, 'an approved applicant joins by inserting their own member row');
  reset role;
  perform public._ok((select count(*) from public.circle_join_requests where circle_id = public._c(3) and user_id = public._u(5)) = 0,
    'the approval is consumed');

  -- A stranger without an approval still cannot self-insert.
  perform public._as(public._u(6));
  e := public._err(format('insert into public.circle_members (circle_id, user_id, role) values (%L, %L, %L)', public._c(1), public._u(6), 'member'));
  perform public._ok(e is not null, 'self-insert without an approved request is refused');

  -- adopt_local_circle
  perform public._ok(public.adopt_local_circle(public._c(6), 'Local crew', 'private', null, null, null, null, '{}', null, false, null) = 'created',
    'adopt_local_circle creates the circle');
  perform public._ok((select role from public.circle_members where circle_id = public._c(6) and user_id = public._u(6)) = 'owner',
    'adopt_local_circle makes the caller its owner member');
  reset role;

  -- Promoting an existing member is an update and still works for the owner.
  perform public._as(public._u(1));
  update public.circle_members set role = 'admin' where circle_id = public._c(2) and user_id = public._u(2);
  perform public._ok((select role from public.circle_members where circle_id = public._c(2) and user_id = public._u(2)) = 'admin',
    'owner can still promote an existing member');
  reset role;
end $$;

-- 4. Sensor and place progress stays with its owner ------------------------------------------------------------------
insert into public.goals (id, owner_id, title, category, metric_kind, target_value, cadence, visibility) values
  ('90000000-0b00-4000-8000-000000000042', public._u(1), 'Gym', 'fitness', 'completion', 1, 'daily', 'public');
insert into public.progress_entries (goal_id, owner_id, value, source, evidence) values
  ('90000000-0b00-4000-8000-000000000042', public._u(1), 1, 'manual', 'self_reported'),
  ('90000000-0b00-4000-8000-000000000042', public._u(1), 1, 'timer', 'device_corroborated'),
  ('90000000-0b00-4000-8000-000000000042', public._u(1), 1, 'health_kit', 'device_corroborated'),
  ('90000000-0b00-4000-8000-000000000042', public._u(1), 1, 'location', 'attendance_detected'),
  ('90000000-0b00-4000-8000-000000000042', public._u(1), 1, 'motion', 'device_corroborated'),
  ('90000000-0b00-4000-8000-000000000042', public._u(1), 1, 'manual', 'attendance_detected');

do $$
begin
  perform public._as(public._u(3));
  perform public._ok((select count(*) from public.goals where id = '90000000-0b00-4000-8000-000000000042') = 1, 'a viewer sees the public goal');
  perform public._ok((select array_agg(source order by source) from public.progress_entries
                      where goal_id = '90000000-0b00-4000-8000-000000000042') = array['manual', 'timer'],
    'a viewer sees only manual and timer entries');
  perform public._ok((select count(*) from public.progress_entries where source in ('health_kit', 'location', 'motion')
                      or evidence = 'attendance_detected') = 0, 'a viewer sees no health, location, motion or attendance entry');
  perform public._as(public._u(1));
  perform public._ok((select count(*) from public.progress_entries where goal_id = '90000000-0b00-4000-8000-000000000042') = 6,
    'the owner still sees every own entry');
  reset role;
end $$;

do $$ begin raise notice 'friends_beta_security: all checks passed'; end $$;
rollback;
