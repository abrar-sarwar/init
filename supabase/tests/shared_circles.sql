-- Shared circles (migration 0029): creation, invite codes, redeeming, member limits, blocks, request-only and open
-- admission, roles, leaving and removing, ownership transfer, the typed circle cards, discovery, adoption of device-local
-- circles, rate limiting, privileges and account deletion. Every check runs as the `authenticated` role with the given
-- user as JWT subject. Run on a disposable local database only; everything rolls back.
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

-- Runs a statement as the current role and returns the error message, or null when it worked.
create or replace function public._err(stmt text) returns text language plpgsql as $$
begin execute stmt; return null; exception when others then return sqlerrm; end $$;

create or replace function public._u(n integer) returns uuid language sql immutable as
  $$ select (lpad(n::text, 8, '0') || '-0a00-4000-8000-000000000000')::uuid $$;
create or replace function public._c(n integer) returns uuid language sql immutable as
  $$ select (lpad(n::text, 8, '0') || '-0c00-4000-8000-000000000000')::uuid $$;

-- 1 Alex, 2 Bea, 3 Cam (stranger), 4 Dee, 5 Eve, 6 Fay, 7 Gus
insert into auth.users (id) select public._u(g) from generate_series(1, 9) g;

-- 1. Creating a circle makes the creator the owner member and gives it a code ------------------------------------------
do $$
declare code text; n integer;
begin
  perform public._as(public._u(1));
  insert into public.circles (id, owner_id, name, visibility, about, rules, member_limit, theme_id, is_official)
  values (public._c(1), public._u(1), 'Alex invite crew', 'invite_only', 'about', 'rules', 5, 'forest', true);
  perform public._ok((select role from public.circle_members where circle_id = public._c(1) and user_id = public._u(1)) = 'owner',
    'creating a circle makes the creator its owner member');
  perform public._ok((select is_official from public.circles where id = public._c(1)) is false, 'a client cannot make a circle official');
  select i.code into code from public.circle_invites i where i.circle_id = public._c(1);
  perform public._ok(code ~ '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{10}$', 'the owner reads a 10-character unambiguous code right after creating');
  perform public._as(public._u(3));
  select count(*) into n from public.circle_invites where circle_id = public._c(1);
  perform public._ok(n = 0, 'a stranger cannot read the code');
  select count(*) into n from public.circle_members where circle_id = public._c(1);
  perform public._ok(n = 0, 'a stranger cannot read the members');
  perform public._ok((select count(*) from public.circle_members_public(public._c(1))) = 0, 'circle_members_public is empty for a stranger');
  perform public._ok((select count(*) from public.circle_detail(public._c(1))) = 0, 'an invite-only circle has no detail for a stranger');
  perform public._ok((select count(*) from public.circles where id = public._c(1)) = 0, 'an invite-only circle row is invisible to a stranger');
  reset role;
end $$;

-- 2. Redeeming ------------------------------------------------------------------------------------------------------------
do $$
declare code text; got uuid;
begin
  select i.code into code from public.circle_invites i where i.circle_id = public._c(1);
  perform public._as(public._u(2));
  got := public.redeem_circle_invite(lower(substr(code, 1, 5)) || ' - ' || substr(code, 6));
  perform public._ok(got = public._c(1), 'redeeming a code (any case, spaces and hyphens) returns the circle id');
  perform public._ok((select role from public.circle_members where circle_id = public._c(1) and user_id = public._u(2)) = 'member',
    'the redeemer is a plain member');
  perform public._ok(public.redeem_circle_invite(code) = public._c(1), 'redeeming again is a no-op that still succeeds');
  perform public._ok((select count(*) from public.circle_members where circle_id = public._c(1)) = 2, 'no duplicate membership');
  perform public._ok((select i.code from public.circle_invites i where i.circle_id = public._c(1)) = code, 'a member reads the code of a circle that accepts codes');
  perform public._ok((select count(*) from public.circle_members_public(public._c(1))) = 2, 'a member lists both members');
  perform public._ok((select count(*) from public.circle_members_public(public._c(1)) where handle is not null and display_name is not null) = 2,
    'the member list carries their public profile');
  perform public._ok((select count(*) from public.circle_detail(public._c(1)) where my_role = 'member' and member_count = 2) = 1,
    'circle_detail shows the member their role and the count');
  perform public._ok((select count(*) from public.my_circles()) = 1, 'my_circles lists the circle');
  reset role;
end $$;

-- 3. Uniform failure ------------------------------------------------------------------------------------------------------
do $$
declare wrong uuid; ro text; pr text; open_code text;
begin
  perform public._as(public._u(1));
  insert into public.circles (id, owner_id, name, visibility) values
    (public._c(2), public._u(1), 'Request only', 'request_only'),
    (public._c(3), public._u(1), 'Private one', 'private'),
    (public._c(4), public._u(1), 'Open crew', 'public');
  reset role;
  select i.code into ro from public.circle_invites i where i.circle_id = public._c(2);
  select i.code into pr from public.circle_invites i where i.circle_id = public._c(3);
  perform public._as(public._u(3));
  perform public._ok(public.redeem_circle_invite('ZZZZZZZZZZ') is null, 'an unknown code fails with null');
  perform public._ok(public.redeem_circle_invite('') is null and public.redeem_circle_invite(null) is null, 'an empty or null code fails with null');
  perform public._ok(public.redeem_circle_invite(ro) is null, 'the code of a request-only circle fails exactly like an unknown one');
  perform public._ok(public.redeem_circle_invite(pr) is null, 'the code of a private circle fails exactly like an unknown one');
  perform public._ok((select count(*) from public.circle_members where user_id = public._u(3)) = 0, 'Cam joined nothing');
  perform public._ok((select count(*) from public.circle_invite_attempts where user_id = public._u(3)) = 5, 'failures are recorded for the rate limit');
  reset role;
end $$;

-- 4. Member limit ---------------------------------------------------------------------------------------------------------
do $$
declare code text; e text;
begin
  perform public._as(public._u(1));
  insert into public.circles (id, owner_id, name, visibility, member_limit) values (public._c(5), public._u(1), 'Tiny', 'invite_only', 2);
  reset role;
  select i.code into code from public.circle_invites i where i.circle_id = public._c(5);
  perform public._as(public._u(2));
  perform public._ok(public.redeem_circle_invite(code) = public._c(5), 'the second seat can be taken');
  perform public._as(public._u(4));
  perform public._ok(public.redeem_circle_invite(code) is null, 'a full circle answers like a wrong code');
  perform public._ok((select count(*) from public.circle_members where circle_id = public._c(5)) = 0, 'Dee could not read members, and was not added');
  reset role;
  perform public._ok((select count(*) from public.circle_members where circle_id = public._c(5)) = 2, 'the limit held');
  -- limit below members
  perform public._as(public._u(1));
  e := public._err('update public.circles set member_limit = 1 where id = ''' || public._c(5) || '''');
  perform public._ok(e = 'limit_below_members', 'a limit below the current members is refused');
  e := public._err('update public.circles set member_limit = 2 where id = ''' || public._c(5) || '''');
  perform public._ok(e is null, 'a limit equal to the members is fine');
  -- the owner cannot sidestep the limit by inserting directly
  e := public._err('insert into public.circle_members (circle_id, user_id, role) values (''' || public._c(5) || ''', ''' || public._u(5) || ''', ''member'')');
  perform public._ok(e = 'circle_full', 'a direct owner insert cannot exceed the limit');
  reset role;
end $$;

-- 5. Open circles, request-only circles and requests ------------------------------------------------------------------------
do $$
declare e text;
begin
  perform public._as(public._u(2));
  perform public.join_public_circle(public._c(4));
  perform public._ok((select role from public.circle_members where circle_id = public._c(4) and user_id = public._u(2)) = 'member', 'joining an open circle works');
  perform public.join_public_circle(public._c(4));
  perform public._ok((select count(*) from public.circle_members where circle_id = public._c(4) and user_id = public._u(2)) = 1, 'joining twice is a no-op');
  perform public._ok(public._err('select public.join_public_circle(''' || public._c(2) || ''')') = 'not_allowed', 'a request-only circle cannot be joined directly');
  perform public._ok(public._err('select public.join_public_circle(''' || public._c(3) || ''')') = 'not_allowed', 'a private circle cannot be joined');
  perform public._as(public._u(9));
  perform public._ok(public._err('select public.join_public_circle(''' || public._c(1) || ''')') = 'not_allowed', 'an invite-only circle cannot be joined without its code');
  perform public._as(public._u(2));
  perform public._ok(public._err('select public.join_public_circle(''' || public._c(99) || ''')') = 'no_such_circle', 'a missing circle is reported as such');
  perform public._ok(public._err('select public.request_to_join_circle(''' || public._c(4) || ''')') is null, 'requesting an already-joined circle is a no-op');
  perform public._ok(public._err('select public.request_to_join_circle(''' || public._c(3) || ''')') = 'not_allowed', 'a private circle takes no requests');

  -- Bea may not self-admit with the marker or by inserting a membership row.
  e := public._err('insert into public.circle_members (circle_id, user_id, role) values (''' || public._c(2) || ''', ''' || public._u(2) || ''', ''member'')');
  perform public._ok(e is not null, 'a direct self-insert without an approved request is refused');
  e := public._err('select set_config(''init.circle_admission'', ''' || public._c(2) || ':' || public._u(2) || ''', true)');
  e := public._err('insert into public.circle_members (circle_id, user_id, role) values (''' || public._c(2) || ''', ''' || public._u(2) || ''', ''member'')');
  perform public._ok(e is not null, 'even with the admission marker set, the row policy still refuses a self-insert');
  reset role;

  perform public._as(public._u(3));
  perform public.request_to_join_circle(public._c(2));
  perform public.request_to_join_circle(public._c(2));
  perform public._ok((select count(*) from public.circle_join_requests where circle_id = public._c(2) and user_id = public._u(3)) = 1, 'a request is idempotent');
  perform public._ok((select my_request_pending from public.circle_detail(public._c(2))), 'the requester sees their request pending');
  perform public._ok(public._err('select * from public.pending_circle_requests(''' || public._c(2) || ''')') is null
    and (select count(*) from public.pending_circle_requests(public._c(2))) = 0, 'a requester cannot list requests');
  perform public._ok(public._err('select public.resolve_circle_request(''' || public._c(2) || ''', ''' || public._u(3) || ''', true)') = 'not_allowed', 'a requester cannot approve themselves');
  reset role;

  perform public._as(public._u(4));
  perform public.request_to_join_circle(public._c(2));
  perform public._as(public._u(1));
  perform public._ok((select count(*) from public.pending_circle_requests(public._c(2))) = 2, 'the owner lists both pending requests with profiles');
  perform public.resolve_circle_request(public._c(2), public._u(3), true);
  perform public._ok((select role from public.circle_members where circle_id = public._c(2) and user_id = public._u(3)) = 'member', 'approving admits the person');
  perform public.resolve_circle_request(public._c(2), public._u(4), false);
  perform public._ok(not exists (select 1 from public.circle_members where circle_id = public._c(2) and user_id = public._u(4)), 'declining admits nobody');
  perform public._ok((select count(*) from public.pending_circle_requests(public._c(2))) = 0, 'no request is left pending');
  perform public._ok(public._err('select public.resolve_circle_request(''' || public._c(2) || ''', ''' || public._u(4) || ''', true)') = 'no_such_request', 'resolving a request that is gone says so');
  reset role;
  perform public._as(public._u(4));
  perform public.request_to_join_circle(public._c(2));
  perform public._ok((select count(*) from public.circle_join_requests where circle_id = public._c(2) and user_id = public._u(4)) = 1, 'a declined person may ask again');
  reset role;
end $$;

-- 6. Blocks -----------------------------------------------------------------------------------------------------------------
do $$
declare code text;
begin
  select i.code into code from public.circle_invites i where i.circle_id = public._c(1);
  -- Eve blocked Alex; Alex blocked Fay.
  insert into public.user_blocks (blocker_id, blocked_id) values (public._u(5), public._u(1)), (public._u(1), public._u(6));
  perform public._as(public._u(5));
  perform public._ok(public.redeem_circle_invite(code) is null, 'someone who blocked the owner cannot redeem');
  perform public._ok(public._err('select public.join_public_circle(''' || public._c(4) || ''')') = 'not_allowed', 'nor join an open circle of a blocked owner');
  perform public._ok((select count(*) from public.discoverable_circles() where owner_id = public._u(1)) = 0, 'discovery hides circles of a blocked owner');
  perform public._ok((select count(*) from public.circle_detail(public._c(4))) = 0, 'and so does the detail of an open circle');
  perform public._ok((select count(*) from public.circles where id = public._c(4)) = 0, 'and the circle row');
  perform public._as(public._u(6));
  perform public._ok(public.redeem_circle_invite(code) is null, 'someone the owner blocked cannot redeem either');
  perform public._ok(public._err('select public.request_to_join_circle(''' || public._c(2) || ''')') = 'not_allowed', 'nor request');
  reset role;
  -- A member who blocked another member does not see them in the list.
  insert into public.user_blocks (blocker_id, blocked_id) values (public._u(2), public._u(3));
  perform public._as(public._u(2));
  perform public._ok((select count(*) from public.circle_members_public(public._c(2)) where user_id = public._u(3)) = 0, 'a blocked member is left out of the list, both directions');
  perform public._as(public._u(3));
  perform public._ok((select count(*) from public.circle_members_public(public._c(2)) where user_id = public._u(2)) = 0, 'and the blocker does not see the blocked person either');
  reset role;
  delete from public.user_blocks where blocker_id in (public._u(5), public._u(1), public._u(2));
end $$;

-- 7. Leaving, removing, roles, transfer ---------------------------------------------------------------------------------------
do $$
declare code text;
begin
  perform public._as(public._u(1));
  perform public._ok(public._err('select public.leave_circle(''' || public._c(1) || ''')') = 'owner_cannot_leave', 'the owner cannot leave without a transfer');
  perform public._ok(public._err('select public.remove_circle_member(''' || public._c(1) || ''', ''' || public._u(1) || ''')') = 'not_allowed', 'the owner cannot remove themself');
  -- Make Bea admin, add Cam and Dee as members of c1 (invite-only) through the code.
  select i.code into code from public.circle_invites i where i.circle_id = public._c(1);
  perform public._as(public._u(3)); perform public.redeem_circle_invite(code);
  perform public._as(public._u(4)); perform public.redeem_circle_invite(code);
  perform public._as(public._u(1));
  update public.circle_members set role = 'admin' where circle_id = public._c(1) and user_id = public._u(2);
  perform public._as(public._u(4));
  perform public._ok(public._err('select public.remove_circle_member(''' || public._c(1) || ''', ''' || public._u(3) || ''')') = 'not_allowed', 'a plain member cannot remove anyone');
  perform public._ok(public._err('select public.regenerate_circle_invite(''' || public._c(1) || ''')') = 'not_allowed', 'a plain member cannot regenerate the code');
  perform public._as(public._u(2));
  perform public._ok(public._err('select public.remove_circle_member(''' || public._c(1) || ''', ''' || public._u(1) || ''')') = 'not_allowed', 'an admin cannot remove the owner');
  perform public.remove_circle_member(public._c(1), public._u(3));
  perform public._ok(not exists (select 1 from public.circle_members where circle_id = public._c(1) and user_id = public._u(3)), 'an admin removes a plain member');
  perform public._ok(public._err('delete from public.circle_members where circle_id = ''' || public._c(1) || ''' and role = ''owner''') is null
    and exists (select 1 from public.circle_members where circle_id = public._c(1) and role = 'owner'), 'a direct delete of the owner row removes nothing');
  reset role;
end $$;

-- Removal is not a ban: a removed person with a valid code can come back. Rotating the code ends that.
do $$
declare old text; fresh text;
begin
  select i.code into old from public.circle_invites i where i.circle_id = public._c(1);
  perform public._as(public._u(2));
  fresh := public.regenerate_circle_invite(public._c(1));
  perform public._ok(fresh <> old and fresh ~ '^[A-Z2-9]{10}$', 'an admin regenerates a new code');
  perform public._as(public._u(7));
  perform public._ok(public.redeem_circle_invite(old) is null, 'the old code no longer works');
  perform public._ok(public.redeem_circle_invite(fresh) = public._c(1), 'the new code works');
  reset role;
end $$;

do $$
declare e text;
begin
  perform public._as(public._u(1));
  -- Promote Dee to admin, then an admin cannot remove an admin; the owner can.
  update public.circle_members set role = 'admin' where circle_id = public._c(1) and user_id = public._u(4);
  perform public._as(public._u(2));
  perform public._ok(public._err('select public.remove_circle_member(''' || public._c(1) || ''', ''' || public._u(4) || ''')') = 'not_allowed', 'an admin cannot remove another admin');
  perform public._as(public._u(1));
  perform public.remove_circle_member(public._c(1), public._u(4));
  perform public._ok(not exists (select 1 from public.circle_members where circle_id = public._c(1) and user_id = public._u(4)), 'the owner removes an admin');
  -- Leaving
  perform public._as(public._u(7));
  perform public.leave_circle(public._c(1));
  perform public._ok(not exists (select 1 from public.circle_members where circle_id = public._c(1) and user_id = public._u(7)), 'a member leaves');
  perform public.leave_circle(public._c(1));
  perform public._ok(true, 'leaving again is a no-op');
  -- Transfer
  perform public._as(public._u(2));
  perform public._ok(public._err('select public.transfer_circle_ownership(''' || public._c(1) || ''', ''' || public._u(2) || ''')') = 'not_allowed', 'only the owner transfers ownership');
  perform public._as(public._u(1));
  perform public._ok(public._err('select public.transfer_circle_ownership(''' || public._c(1) || ''', ''' || public._u(8) || ''')') = 'not_allowed', 'ownership goes to a member only');
  perform public.transfer_circle_ownership(public._c(1), public._u(2));
  perform public._ok((select owner_id from public.circles where id = public._c(1)) = public._u(2)
    and (select role from public.circle_members where circle_id = public._c(1) and user_id = public._u(2)) = 'owner'
    and (select role from public.circle_members where circle_id = public._c(1) and user_id = public._u(1)) = 'admin', 'ownership moves and the old owner becomes admin');
  perform public.leave_circle(public._c(1));
  perform public._ok(not exists (select 1 from public.circle_members where circle_id = public._c(1) and user_id = public._u(1)), 'the former owner can now leave');
  reset role;
end $$;

-- 8. Discovery ------------------------------------------------------------------------------------------------------------------
do $$
declare cols text;
begin
  perform public._as(public._u(9));
  perform public._ok((select count(*) from public.discoverable_circles()) >= 2
    and not exists (select 1 from public.discoverable_circles() where visibility in ('private', 'invite_only')), 'discovery lists public and request-only circles only');
  perform public._ok(exists (select 1 from public.discoverable_circles() where id = public._c(4)) and exists (select 1 from public.discoverable_circles() where id = public._c(2)), 'both discoverable circles are listed');
  perform public._ok(not exists (select 1 from public.discoverable_circles() where id = public._c(3)), 'a private circle is never listed');
  select string_agg(a.attname, ',') into cols from pg_attribute a where a.attrelid = 'public.circle_card'::regclass and a.attnum > 0 and not a.attisdropped;
  perform public._ok(cols !~ 'code|invite', 'the card type has no invite code column');
  perform public._ok((select member_count from public.circle_detail(public._c(4))) >= 2, 'a discoverable circle detail carries its member count');
  perform public._ok((select count(*) from public.circle_detail(public._c(3))) = 0, 'a private circle has no detail for outsiders');
  perform public._ok((select count(*) from public.circle_invites) = 0, 'a bystander reads no invite codes at all');
  reset role;
end $$;

-- 9. Rate limit --------------------------------------------------------------------------------------------------------------------
do $$
declare code text; i integer;
begin
  select i2.code into code from public.circle_invites i2 where i2.circle_id = public._c(1);
  perform public._as(public._u(8));
  for i in 1 .. 8 loop
    perform public.redeem_circle_invite('ABCDEFGHJK');
  end loop;
  perform public._ok(public._err('select public.redeem_circle_invite(''ABCDEFGHJK'')') = 'rate_limited', 'the ninth failed guess in ten minutes is refused');
  perform public._ok(public._err('select public.redeem_circle_invite(''' || code || ''')') = 'rate_limited', 'even a valid code is refused while limited');
  reset role;
  update public.circle_invite_attempts set attempted_at = now() - interval '11 minutes' where user_id = public._u(8);
  perform public._as(public._u(8));
  perform public._ok(public.redeem_circle_invite(code) = public._c(1), 'the limit lifts after the window');
  reset role;
end $$;

-- 10. Circle cap and guards ----------------------------------------------------------------------------------------------------------
do $$
declare i integer; e text;
begin
  perform public._as(public._u(9));
  for i in 1 .. 50 loop
    insert into public.circles (owner_id, name) values (public._u(9), 'bulk ' || i);
  end loop;
  e := public._err('insert into public.circles (owner_id, name) values (''' || public._u(9) || ''', ''one too many'')');
  perform public._ok(e = 'too_many_circles', 'a person owns at most 50 circles');
  reset role;
end $$;

-- 11. Adoption of a device-local circle --------------------------------------------------------------------------------------------------
do $$
declare r text;
begin
  perform public._as(public._u(3));
  r := public.adopt_local_circle(public._c(20), 'From my phone', 'invite_only', 'tag', 'about', 'rules', 8, array['education'], 'forest', true, now() - interval '30 days');
  perform public._ok(r = 'created', 'a local circle is adopted under its own id');
  perform public._ok((select role from public.circle_members where circle_id = public._c(20) and user_id = public._u(3)) = 'owner'
    and (select created_at from public.circles where id = public._c(20)) < now() - interval '29 days', 'the caller owns it and the original creation time is kept');
  perform public._ok(exists (select 1 from public.circle_invites where circle_id = public._c(20)), 'it has a server code');
  perform public._ok(public.adopt_local_circle(public._c(20), 'From my phone', 'invite_only', null, null, null, null, null, null, null, null) = 'exists', 'adopting twice is idempotent');
  perform public._as(public._u(4));
  perform public._ok(public._err('select public.adopt_local_circle(''' || public._c(20) || ''', ''Steal'', ''public'', null, null, null, null, null, null, null, null)') = 'not_allowed', 'an id owned by someone else is refused');
  perform public._ok(public._err('select public.adopt_local_circle(''' || public._c(21) || ''', ''Bad'', ''everyone'', null, null, null, null, null, null, null, null)') = 'not_allowed', 'an unknown visibility is refused');
  perform public._ok(public._err('select public.adopt_local_circle(''' || public._c(21) || ''', '''', ''private'', null, null, null, null, null, null, null, null)') is not null, 'an empty name is refused by the table constraint');
  reset role;
end $$;

-- 12. Privileges ----------------------------------------------------------------------------------------------------------------------------
do $$
declare f text; bad text := '';
begin
  foreach f in array array[
    'public.redeem_circle_invite(text)', 'public.join_public_circle(uuid)', 'public.request_to_join_circle(uuid)',
    'public.pending_circle_requests(uuid)', 'public.resolve_circle_request(uuid,uuid,boolean)', 'public.leave_circle(uuid)',
    'public.remove_circle_member(uuid,uuid)', 'public.transfer_circle_ownership(uuid,uuid)', 'public.regenerate_circle_invite(uuid)',
    'public.circle_members_public(uuid)', 'public.my_circles()', 'public.discoverable_circles()', 'public.circle_detail(uuid)',
    'public.adopt_local_circle(uuid,text,text,text,text,text,integer,text[],text,boolean,timestamptz)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('public', f, 'execute')
       or not has_function_privilege('authenticated', f, 'execute') then bad := bad || ' ' || f; end if;
  end loop;
  perform public._ok(bad = '', 'every circle function is closed to anon and public and open to signed-in people:' || bad);
  bad := '';
  for f in
    select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'init_authorization')
      and p.proname in ('redeem_circle_invite', 'join_public_circle', 'request_to_join_circle', 'pending_circle_requests', 'resolve_circle_request',
        'leave_circle', 'remove_circle_member', 'transfer_circle_ownership', 'regenerate_circle_invite', 'circle_members_public', 'my_circles',
        'discoverable_circles', 'circle_detail', 'adopt_local_circle', 'circle_cards', 'admit_circle_member', 'enforce_circle_admission',
        'handle_new_circle_invite', 'make_circle_invite_code', 'blocked_with_circle_staff', 'circle_accepts_codes')
      and not (p.prosecdef and exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""'))
  loop bad := bad || ' ' || f; end loop;
  perform public._ok(bad = '', 'every 0029 function is SECURITY DEFINER with an empty search_path:' || bad);
  bad := '';
  for f in
    select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'init_authorization' and p.proname in ('circle_cards', 'admit_circle_member', 'make_circle_invite_code', 'blocked_with_circle_staff')
      and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))
  loop bad := bad || ' ' || f; end loop;
  perform public._ok(bad = '', 'the private helpers are not callable by API roles:' || bad);
  perform public._ok(not has_table_privilege('anon', 'public.circle_invites', 'select') and not has_table_privilege('authenticated', 'public.circle_invites', 'insert')
    and not has_table_privilege('authenticated', 'public.circle_invites', 'update') and not has_table_privilege('authenticated', 'public.circle_invites', 'delete'),
    'invite codes are read-only to signed-in people and invisible to anon');
end $$;

-- 13. Account deletion ----------------------------------------------------------------------------------------------------------------------
do $$
declare owner_before uuid;
begin
  -- A member leaves the platform: the circle keeps going.
  delete from auth.users where id = public._u(7);
  perform public._ok(exists (select 1 from public.circles where id = public._c(1)), 'deleting a member leaves the circle');
  perform public._ok(not exists (select 1 from public.circle_invite_attempts where user_id = public._u(7)), 'and removes their attempts');
  -- The owner of c1 (Bea) leaves: ownership passes on; the code row stays with the circle.
  select owner_id into owner_before from public.circles where id = public._c(1);
  delete from auth.users where id = owner_before;
  perform public._ok((select owner_id from public.circles where id = public._c(1)) <> owner_before
    and exists (select 1 from public.circle_members where circle_id = public._c(1) and role = 'owner'), 'deleting an owner hands the circle over');
  perform public._ok(exists (select 1 from public.circle_invites where circle_id = public._c(1)), 'the circle keeps its code');
  -- A sole owner: the circle, its code and its members go.
  delete from auth.users where id = public._u(3);
  perform public._ok(not exists (select 1 from public.circles where id = public._c(20)) and not exists (select 1 from public.circle_invites where circle_id = public._c(20)),
    'a circle whose only member is deleted leaves nothing behind, code included');
end $$;

rollback;
