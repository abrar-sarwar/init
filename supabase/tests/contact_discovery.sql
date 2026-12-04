-- Contact discovery (migration 0013): opt-in, verified identifiers only, nothing leaked or stored,
-- rate limited, block-aware. Run on a disposable local database only.
begin;

-- 0045 makes trusting email_confirmed_at a switch (off on the auto-confirming hosted project); this file checks 0013's
-- rules with it on. supabase/tests/discovery_proven_email.sql checks the default.
create or replace function init_discovery.trusts_confirmed_email() returns boolean language sql immutable set search_path = '' as $f$ select true $f$;

insert into auth.users (id, email, email_confirmed_at, phone, phone_confirmed_at) values
  ('a4000000-0000-4000-8000-00000000000a', 'asker@example.com', now(), null, null),
  ('b4000000-0000-4000-8000-00000000000b', 'Opted.In@Example.com', now(), '15551230001', now()),  -- verified, opts in
  ('c4000000-0000-4000-8000-00000000000c', 'private@example.com', now(), '15551230002', now()),   -- verified, never opts in
  ('d4000000-0000-4000-8000-00000000000d', 'unverified@example.com', null, '15551230003', null),  -- opts in, not verified
  ('e4000000-0000-4000-8000-00000000000e', 'blocker@example.com', now(), null, null);             -- opts in, then blocks the asker

set local role authenticated;

select set_config('request.jwt.claim.sub', 'b4000000-0000-4000-8000-00000000000b', true);
select public.set_discovery_settings(true, true);
select set_config('request.jwt.claim.sub', 'd4000000-0000-4000-8000-00000000000d', true);
select public.set_discovery_settings(true, true);
select set_config('request.jwt.claim.sub', 'e4000000-0000-4000-8000-00000000000e', true);
select public.set_discovery_settings(true, false);
insert into public.user_blocks (blocker_id, blocked_id) values ('e4000000-0000-4000-8000-00000000000e', 'a4000000-0000-4000-8000-00000000000a');

select set_config('request.jwt.claim.sub', 'a4000000-0000-4000-8000-00000000000a', true);
do $$
declare
  found_count integer;
begin
  -- Defaults are off, and the caller learns only whether their identifiers are verified.
  if (select "byEmail" or "byPhone" from public.my_discovery_settings()) or not (select "emailVerified" from public.my_discovery_settings()) then
    raise exception 'discovery should start off, with the verified email reported as verified';
  end if;
  create temporary table found on commit drop as
    select * from public.match_contacts(
      array['opted.in@example.com', 'private@example.com', 'unverified@example.com', 'blocker@example.com', 'asker@example.com', 'nobody@example.com'],
      array['+1 (555) 123-0001', '+15551230002', '+15551230003']
    );
  select count(*) into found_count from found;
  -- Only the opted-in, verified account is found: once by email (index 0), once by phone (index 0).
  if found_count <> 2 or exists (select from found where id <> 'b4000000-0000-4000-8000-00000000000b') then
    raise exception 'expected only the opted-in verified account, found %', found_count;
  end if;
  if not exists (select from found where list = 'email' and "index" = 0) or not exists (select from found where list = 'phone' and "index" = 0) then
    raise exception 'matches should report the position they came from';
  end if;
  if (select relationship from found limit 1) <> 'none' then
    raise exception 'a stranger should be reported as no relationship';
  end if;
end;
$$;

-- Nothing that was sent is stored anywhere a role can read, and no identifier comes back.
reset role;
do $$
begin
  if exists (select from information_schema.columns
             where table_schema = 'public' and table_name in ('discovery_settings', 'contact_match_usage')
               and column_name in ('email', 'phone', 'contact', 'hash')) then
    raise exception 'a discovery table has a column for contact data';
  end if;
  if (select requests from public.contact_match_usage where user_id = 'a4000000-0000-4000-8000-00000000000a') <> 1 then
    raise exception 'usage should count one request';
  end if;
  if exists (select 1 from information_schema.routines r
             join information_schema.parameters p on p.specific_name = r.specific_name
             where r.routine_name = 'match_contacts' and p.parameter_mode = 'OUT' and p.parameter_name in ('email', 'phone')) then
    raise exception 'match_contacts returns contact details';
  end if;
end;
$$;
set local role authenticated;

-- Rate limit: five requests a day, and a bounded list.
select set_config('request.jwt.claim.sub', 'a4000000-0000-4000-8000-00000000000a', true);
do $$
begin
  perform public.match_contacts(array['x@example.com'], null);
  perform public.match_contacts(array['x@example.com'], null);
  perform public.match_contacts(array['x@example.com'], null);
  perform public.match_contacts(array['x@example.com'], null);
  begin
    perform public.match_contacts(array['x@example.com'], null);
    raise exception 'a sixth request in a day was allowed';
  exception when program_limit_exceeded then
    null;
  end;
end;
$$;
do $$
begin
  begin
    perform public.match_contacts(array(select 'p' || g || '@example.com' from generate_series(1, 501) g), null);
    raise exception 'a list over 500 contacts was accepted';
  exception when invalid_parameter_value then
    null;
  end;
end;
$$;

-- Someone who opted in and then turned it off can't be found any more.
select set_config('request.jwt.claim.sub', 'b4000000-0000-4000-8000-00000000000b', true);
select public.set_discovery_settings(false, false);
select set_config('request.jwt.claim.sub', 'c4000000-0000-4000-8000-00000000000c', true);
do $$
begin
  if exists (select from public.match_contacts(array['opted.in@example.com'], array['+15551230001'])) then
    raise exception 'an account that turned discovery off was found';
  end if;
  if exists (select from public.discovery_settings where user_id <> 'c4000000-0000-4000-8000-00000000000c') then
    raise exception 'another account''s discovery settings are readable';
  end if;
end;
$$;

reset role;
set local role anon;
do $$
begin
  begin
    perform public.match_contacts(array['opted.in@example.com'], null);
    raise exception 'the anonymous role can match contacts';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;

reset role;
rollback;
\echo 'contact_discovery: all checks passed'
