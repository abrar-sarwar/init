-- Creating and joining group commitments (migration 0021): who may start which mode, who is invited, declining
-- and being asked again, leaving, removal, blocks, and no leakage across circles.
-- Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a7000000-0000-4000-8000-00000000000a'), -- circle owner
  ('b7000000-0000-4000-8000-00000000000b'), -- circle admin
  ('c7000000-0000-4000-8000-00000000000c'), -- member who creates
  ('d7000000-0000-4000-8000-00000000000d'), -- member who answers
  ('e7000000-0000-4000-8000-00000000000e'), -- member blocked with the creator
  ('f7000000-0000-4000-8000-00000000000f'), -- not in the circle
  ('a8000000-0000-4000-8000-00000000000a'); -- owner of another circle

insert into public.circles (id, owner_id, name, visibility) values
  ('f7000000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-00000000000a', 'Invitation circle', 'private'),
  ('f7000000-0000-4000-8000-000000000002', 'a8000000-0000-4000-8000-00000000000a', 'Other circle', 'private');
select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-00000000000a', true);
insert into public.circle_members (circle_id, user_id, role) values
  ('f7000000-0000-4000-8000-000000000001', 'b7000000-0000-4000-8000-00000000000b', 'admin'),
  ('f7000000-0000-4000-8000-000000000001', 'c7000000-0000-4000-8000-00000000000c', 'member'),
  ('f7000000-0000-4000-8000-000000000001', 'd7000000-0000-4000-8000-00000000000d', 'member'),
  ('f7000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-00000000000e', 'member');

-- The creator and one member have blocked each other.
insert into public.user_blocks (blocker_id, blocked_id) values
  ('c7000000-0000-4000-8000-00000000000c', 'e7000000-0000-4000-8000-00000000000e');

-- Invitation rows are not readable by API roles; these helpers read them as the database owner.
create function pg_temp.inv(c uuid, u uuid) returns text language sql security definer as
  $f$ select status from public.challenge_invitations where challenge_id = c and invitee_id = u $f$;
create function pg_temp.inv_count(c uuid) returns bigint language sql security definer as
  $f$ select count(*) from public.challenge_invitations where challenge_id = c $f$;
create function pg_temp.member_state(c uuid, u uuid) returns text language sql security definer as
  $f$ select state from public.challenge_members where challenge_id = c and user_id = u $f$;

set local role authenticated;

-- A plain member starts a commitment ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'c7000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if not public.create_group_commitment('c7a00000-0000-4000-8000-000000000001', 'Steps together', '', 'together', 'healthkit.steps', '{}', '{fitness}',
      'f7000000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'a plain member could not start a together commitment';
  end if;
  if not public.create_group_commitment('c7a00000-0000-4000-8000-000000000002', 'Reading side by side', '', 'sideBySide', null, '{}', '{reading}',
      'f7000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'a plain member could not start a side-by-side commitment';
  end if;
  if public.create_group_commitment('c7a00000-0000-4000-8000-000000000003', 'Member ranking', '', 'competitive', 'healthkit.steps', '{}', '{fitness}',
      'f7000000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'amount', true, null) then
    raise exception 'a plain member started a friendly competition';
  end if;
  if exists (select 1 from public.group_challenges where id = 'c7a00000-0000-4000-8000-000000000003') then
    raise exception 'a refused competition left a row behind';
  end if;
  -- Outsiders can't start anything in the circle, whatever the mode.
  perform set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-00000000000f', true);
  if public.create_group_commitment('c7a00000-0000-4000-8000-000000000004', 'Sneaky', '', 'together', 'healthkit.steps', '{}', '{fitness}',
      'f7000000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'a non-member started a commitment in someone else''s circle';
  end if;
  perform set_config('request.jwt.claim.sub', 'a8000000-0000-4000-8000-00000000000a', true);
  if public.create_group_commitment('c7a00000-0000-4000-8000-000000000005', 'Cross circle', '', 'together', 'healthkit.steps', '{}', '{fitness}',
      'f7000000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'another circle''s owner started a commitment here';
  end if;
end;
$$;

-- Admins and owners may start a ranking.
select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not public.create_group_commitment('c7a00000-0000-4000-8000-000000000010', 'Steps showdown', '', 'competitive', 'healthkit.steps', '{}', '{fitness}',
      'f7000000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'amount', true, null) then
    raise exception 'an admin could not start a friendly competition';
  end if;
  -- A sensitive metric is still refused for everyone.
  begin
    perform public.create_group_commitment('c7a00000-0000-4000-8000-000000000011', 'Sleep league', '', 'competitive', 'healthkit.sleep', '{sleep}', '{sleep}',
      'f7000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'amount', true, null);
    raise exception 'a sleep ranking was created';
  exception when check_violation then null;
  end;
end;
$$;
select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not public.create_group_commitment('c7a00000-0000-4000-8000-000000000012', 'Owner showdown', '', 'competitive', 'healthkit.steps', '{}', '{fitness}',
      'f7000000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'amount', true, null) then
    raise exception 'the owner could not start a friendly competition';
  end if;
end;
$$;

-- Who was invited ---------------------------------------------------------------------------------------------------
reset role;
do $$
declare
  c uuid := 'c7a00000-0000-4000-8000-000000000001';
begin
  if pg_temp.inv(c, 'a7000000-0000-4000-8000-00000000000a') <> 'pending' then raise exception 'the owner was not invited'; end if;
  if pg_temp.inv(c, 'b7000000-0000-4000-8000-00000000000b') <> 'pending' then raise exception 'the admin was not invited'; end if;
  if pg_temp.inv(c, 'd7000000-0000-4000-8000-00000000000d') <> 'pending' then raise exception 'a member was not invited'; end if;
  if pg_temp.inv(c, 'e7000000-0000-4000-8000-00000000000e') is not null then raise exception 'a blocked member was invited'; end if;
  if pg_temp.inv(c, 'c7000000-0000-4000-8000-00000000000c') is not null then raise exception 'the creator invited themself'; end if;
  if pg_temp.inv(c, 'f7000000-0000-4000-8000-00000000000f') is not null then raise exception 'an outsider was invited'; end if;
  if pg_temp.inv_count(c) <> 3 then raise exception 'expected exactly three invitations, got %', pg_temp.inv_count(c); end if;
  if pg_temp.member_state(c, 'c7000000-0000-4000-8000-00000000000c') <> 'joined' then raise exception 'the creator is not in'; end if;
  if pg_temp.member_state(c, 'd7000000-0000-4000-8000-00000000000d') is not null then raise exception 'an invitation made someone a member'; end if;
end;
$$;
set local role authenticated;

-- The invitee sees it, with who started it ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'd7000000-0000-4000-8000-00000000000d', true);
do $$
begin
  if (select count(*) from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'the invitee does not see the invitation';
  end if;
  if (select "invitedByID" from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001')
     <> 'c7000000-0000-4000-8000-00000000000c' then
    raise exception 'the invitation does not say who started it';
  end if;
  if (select "myState" from public.list_group_commitments() where id = 'c7a00000-0000-4000-8000-000000000001') <> 'invited' then
    raise exception 'the state of an unanswered invitation is not invited';
  end if;
  -- Decline, then it is no longer in the list, and nothing about the person changed.
  if not public.respond_to_challenge('c7a00000-0000-4000-8000-000000000001', false) then raise exception 'could not decline'; end if;
  if exists (select 1 from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001') then
    raise exception 'a declined invitation is still listed';
  end if;
  -- 0028: accepting a commitment through respond_to_challenge is refused outright (an error naming join_group_commitment).
  begin
    if public.respond_to_challenge('c7a00000-0000-4000-8000-000000000001', true) then raise exception 'a declined invitation was accepted without being asked again'; end if;
  exception when sqlstate '22023' then null;
  end;
end;
$$;

-- A plain member can't ask them again; an admin can -----------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'c7000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if public.invite_to_commitment('c7a00000-0000-4000-8000-000000000001', array['d7000000-0000-4000-8000-00000000000d']::uuid[]) <> 0 then
    raise exception 'a plain member re-invited someone';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if public.invite_to_commitment('c7a00000-0000-4000-8000-000000000001', array['d7000000-0000-4000-8000-00000000000d']::uuid[]) <> 1 then
    raise exception 'the admin could not invite a declined member again';
  end if;
  -- The blocked pair stay apart: the admin can ask the blocked member (the admin is not blocked with them).
  -- But anyone outside the circle is skipped.
  if public.invite_to_commitment('c7a00000-0000-4000-8000-000000000001', array['f7000000-0000-4000-8000-00000000000f']::uuid[]) <> 0 then
    raise exception 'an outsider was invited';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'd7000000-0000-4000-8000-00000000000d', true);
do $$
begin
  if (select count(*) from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'the invitation did not come back';
  end if;
  -- Accept: taking part, sharing done or not done only.
  if not public.join_group_commitment('c7a00000-0000-4000-8000-000000000001', 'UTC', 'completion_only', false, null) then
    raise exception 'could not accept';
  end if;
  if exists (select 1 from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001') then
    raise exception 'an accepted invitation is still listed';
  end if;
  if (select "myState" from public.list_group_commitments() where id = 'c7a00000-0000-4000-8000-000000000001') <> 'joined' then
    raise exception 'the accepted member is not joined';
  end if;
  -- Leave, then be asked back.
  if not public.leave_group_challenge('c7a00000-0000-4000-8000-000000000001') then raise exception 'could not leave'; end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if public.invite_to_commitment('c7a00000-0000-4000-8000-000000000001', array['d7000000-0000-4000-8000-00000000000d']::uuid[]) <> 1 then
    raise exception 'a member who left could not be asked back';
  end if;
  -- Removal outranks: the admin removes a plain member.
  if not public.remove_commitment_member('c7a00000-0000-4000-8000-000000000001', 'd7000000-0000-4000-8000-00000000000d') then
    raise exception 'the admin could not remove a member';
  end if;
  if public.invite_to_commitment('c7a00000-0000-4000-8000-000000000001', array['d7000000-0000-4000-8000-00000000000d']::uuid[]) <> 0 then
    raise exception 'a removed member was invited again';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'd7000000-0000-4000-8000-00000000000d', true);
do $$
begin
  if public.join_group_commitment('c7a00000-0000-4000-8000-000000000001', 'UTC', 'completion_only', false, null) then
    raise exception 'a removed member rejoined';
  end if;
  if exists (select 1 from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001') then
    raise exception 'a removed member is shown the invitation';
  end if;
  if exists (select 1 from public.list_group_commitments() where id = 'c7a00000-0000-4000-8000-000000000001') then
    raise exception 'a removed member still sees the commitment';
  end if;
end;
$$;

-- Blocked people never see or join ------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'e7000000-0000-4000-8000-00000000000e', true);
do $$
begin
  if exists (select 1 from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001') then
    raise exception 'a blocked member is shown the creator''s invitation';
  end if;
  if exists (select 1 from public.list_group_commitments() where id in ('c7a00000-0000-4000-8000-000000000001', 'c7a00000-0000-4000-8000-000000000002')) then
    raise exception 'a blocked member sees the creator''s commitments';
  end if;
  if public.join_group_commitment('c7a00000-0000-4000-8000-000000000001', 'UTC', 'completion_only', false, null) then
    raise exception 'a blocked member joined the creator''s commitment';
  end if;
  -- Other people's commitments in the same circle are still theirs to see.
  if not exists (select 1 from public.list_group_commitments() where id = 'c7a00000-0000-4000-8000-000000000010') then
    raise exception 'a blocked member lost the circle''s other commitments';
  end if;
end;
$$;

-- No leakage across circles ------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-00000000000f', true);
do $$
begin
  if exists (select 1 from public.list_my_commitment_invitations()) then raise exception 'an outsider has invitations'; end if;
  if exists (select 1 from public.list_group_commitments()) then raise exception 'an outsider sees commitments'; end if;
  if public.join_group_commitment('c7a00000-0000-4000-8000-000000000002', 'UTC', 'completion_only', false, null) then
    raise exception 'an outsider joined a circle commitment';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'a8000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if exists (select 1 from public.list_group_commitments()) then raise exception 'another circle''s owner sees these commitments'; end if;
  if public.invite_to_commitment('c7a00000-0000-4000-8000-000000000002', array['a8000000-0000-4000-8000-00000000000a']::uuid[]) <> 0 then
    raise exception 'another circle''s owner invited into this one';
  end if;
end;
$$;

-- Someone who left the circle stops seeing its invitations ---------------------------------------------------------------------
reset role;
delete from public.circle_members where circle_id = 'f7000000-0000-4000-8000-000000000001' and user_id = 'b7000000-0000-4000-8000-00000000000b';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if exists (select 1 from public.list_my_commitment_invitations() where id = 'c7a00000-0000-4000-8000-000000000001') then
    raise exception 'someone who left the circle still has its invitation';
  end if;
end;
$$;

-- A cap on how many a person starts in a day --------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'c7000000-0000-4000-8000-00000000000c', true);
do $$
begin
  -- The creator has started two so far; three more fit.
  for i in 1 .. 3 loop
    if not public.create_group_commitment(('c7a00000-0000-4000-8000-0000000001' || lpad(i::text, 2, '0'))::uuid, 'Another ' || i, '', 'sideBySide', null, '{}', '{reading}',
        'f7000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
      raise exception 'creation % was refused too early', i;
    end if;
  end loop;
  if public.create_group_commitment('c7a00000-0000-4000-8000-000000000199', 'One too many', '', 'sideBySide', null, '{}', '{reading}',
      'f7000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'the daily cap did not hold';
  end if;
  -- A retried create of one that already exists is not counted again.
  if not public.create_group_commitment('c7a00000-0000-4000-8000-000000000101', 'Another 1', '', 'sideBySide', null, '{}', '{reading}',
      'f7000000-0000-4000-8000-000000000001', 0, 'overall', 1, 1, current_date, current_date + 10, 'UTC', 'completion_only', false, null) then
    raise exception 'a retried create was refused';
  end if;
end;
$$;

reset role;
rollback;
\echo 'group_commitment_invitations: all checks passed'
