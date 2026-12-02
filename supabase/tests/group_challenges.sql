-- Group challenges (migration 0012): consent to join, who can be invited, duplicate-proof
-- contributions, privacy. Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a3000000-0000-4000-8000-00000000000a'), -- creator
  ('b3000000-0000-4000-8000-00000000000b'), -- friend
  ('c3000000-0000-4000-8000-00000000000c'), -- stranger
  ('d3000000-0000-4000-8000-00000000000d'); -- friend who will decline

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a3000000-0000-4000-8000-00000000000a', 'b3000000-0000-4000-8000-00000000000b', now()),
  ('d3000000-0000-4000-8000-00000000000d', 'a3000000-0000-4000-8000-00000000000a', now());

set local role authenticated;

-- The creator makes a 14-day study challenge with no circle, and invites two friends and a stranger.
select set_config('request.jwt.claim.sub', 'a3000000-0000-4000-8000-00000000000a', true);
do $$
declare
  invited integer;
begin
  if not public.create_group_challenge('c1a00000-0000-4000-8000-000000000001', '14-day study sprint', 'Different subjects, same two weeks',
      'collective', '{"duration":{}}'::jsonb, 72000, array['education'], null, now() - interval '4 minutes', now() + interval '14 days') then
    raise exception 'the creator could not make a challenge';
  end if;
  invited := public.invite_to_challenge('c1a00000-0000-4000-8000-000000000001',
    array['b3000000-0000-4000-8000-00000000000b', 'c3000000-0000-4000-8000-00000000000c', 'd3000000-0000-4000-8000-00000000000d']::uuid[]);
  if invited <> 2 then
    raise exception 'expected two invitations (friends only), got %', invited;
  end if;
  -- A ranked money challenge is refused outright.
  begin
    perform public.create_group_challenge(gen_random_uuid(), 'Who saves most', '', 'competitive', '{"commitment":{}}'::jsonb, 0,
      array['finance'], null, now(), now() + interval '7 days');
    raise exception 'a ranked finance challenge was accepted';
  exception when check_violation then
    null;
  end;
end;
$$;

-- An invitation alone is not membership.
select set_config('request.jwt.claim.sub', 'b3000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select "myStatus" from public.list_group_challenges()) <> 'pending' then
    raise exception 'the invitee should see a pending invitation';
  end if;
  if public.record_challenge_contribution('c1a00000-0000-4000-8000-000000000001', gen_random_uuid(), 1800, now()) then
    raise exception 'an invitee contributed before accepting';
  end if;
  if exists (select from public.group_challenge_standings('c1a00000-0000-4000-8000-000000000001')) then
    raise exception 'an invitee can see standings before accepting';
  end if;
  -- Accepting enrolls. Answering twice changes nothing.
  if not public.respond_to_challenge('c1a00000-0000-4000-8000-000000000001', true) then
    raise exception 'the invitee could not accept';
  end if;
  if public.respond_to_challenge('c1a00000-0000-4000-8000-000000000001', false) then
    raise exception 'an answered invitation could be answered again';
  end if;
  -- Contributions: one per entry. The same entry again replaces its amount.
  perform public.record_challenge_contribution('c1a00000-0000-4000-8000-000000000001', 'e3000000-0000-4000-8000-000000000001', 1800, now() - interval '2 minutes');
  perform public.record_challenge_contribution('c1a00000-0000-4000-8000-000000000001', 'e3000000-0000-4000-8000-000000000001', 1800, now() - interval '2 minutes');
  perform public.record_challenge_contribution('c1a00000-0000-4000-8000-000000000001', 'e3000000-0000-4000-8000-000000000001', 2400, now() - interval '2 minutes');
  if (select total from public.group_challenge_standings('c1a00000-0000-4000-8000-000000000001')
      where "userID" = 'b3000000-0000-4000-8000-00000000000b') <> 2400 then
    raise exception 'a re-sent entry was counted more than once';
  end if;
  -- Outside the dates, or in the future, is refused.
  if public.record_challenge_contribution('c1a00000-0000-4000-8000-000000000001', gen_random_uuid(), 600, now() - interval '2 days') then
    raise exception 'a contribution from before the challenge was accepted';
  end if;
  if public.record_challenge_contribution('c1a00000-0000-4000-8000-000000000001', gen_random_uuid(), 600, now() + interval '1 day') then
    raise exception 'a future contribution was accepted';
  end if;
  begin
    insert into public.challenge_contributions (challenge_id, user_id, entry_id, amount, recorded_at)
    values ('c1a00000-0000-4000-8000-000000000001', 'a3000000-0000-4000-8000-00000000000a', gen_random_uuid(), 99999, now());
    raise exception 'contributions can be written directly, for someone else';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

-- The other friend declines; the creator withdraws nothing they can't, and sees where each stands.
select set_config('request.jwt.claim.sub', 'd3000000-0000-4000-8000-00000000000d', true);
select public.respond_to_challenge('c1a00000-0000-4000-8000-000000000001', false);
select set_config('request.jwt.claim.sub', 'a3000000-0000-4000-8000-00000000000a', true);
do $$
begin
  if (select string_agg(status, ',' order by status) from public.list_challenge_invitations('c1a00000-0000-4000-8000-000000000001'))
      <> 'accepted,declined' then
    raise exception 'the creator should see one accepted and one declined invitation';
  end if;
  if public.withdraw_challenge_invitation('c1a00000-0000-4000-8000-000000000001', 'b3000000-0000-4000-8000-00000000000b') then
    raise exception 'an accepted invitation was withdrawn';
  end if;
  if (select count(*) from public.group_challenge_standings('c1a00000-0000-4000-8000-000000000001')) <> 2 then
    raise exception 'standings should list the creator and the one who accepted';
  end if;
end;
$$;

-- The stranger sees nothing at all.
select set_config('request.jwt.claim.sub', 'c3000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if exists (select from public.list_group_challenges()) or exists (select from public.group_challenges)
     or exists (select from public.group_challenge_standings('c1a00000-0000-4000-8000-000000000001')) then
    raise exception 'a stranger can see the challenge';
  end if;
  if public.respond_to_challenge('c1a00000-0000-4000-8000-000000000001', true) then
    raise exception 'a stranger joined without an invitation';
  end if;
end;
$$;

-- The member leaves: no more contributions, and they drop off the standings.
select set_config('request.jwt.claim.sub', 'b3000000-0000-4000-8000-00000000000b', true);
do $$
begin
  if not public.leave_group_challenge('c1a00000-0000-4000-8000-000000000001') then
    raise exception 'a member could not leave';
  end if;
  if public.record_challenge_contribution('c1a00000-0000-4000-8000-000000000001', gen_random_uuid(), 600, now()) then
    raise exception 'a member who left still contributed';
  end if;
end;
$$;

reset role;
set local role anon;
do $$
begin
  begin
    perform public.list_group_challenges();
    raise exception 'the anonymous role can list challenges';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

reset role;
rollback;
\echo 'group_challenges: all checks passed'
