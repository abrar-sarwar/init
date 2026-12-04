-- InIt AI alpha controls (migration 0044): only allowlisted testers reach the provider, a tester's own lower limit,
-- the emergency pause, nobody can enrol themselves or read the list, and account deletion removes the row.
-- Run on a disposable local database only (scripts/db-test-stack.sh).
begin;

create temp table chk (name text, ok boolean);
grant all on chk to authenticated;

insert into auth.users (id) values
  ('a2000000-0000-4000-8000-00000000000a'),  -- tester
  ('b2000000-0000-4000-8000-00000000000b'),  -- not enrolled
  ('c2000000-0000-4000-8000-00000000000c');  -- tester whose access was switched off
insert into init_ai.gateway_key (key_hash) values (encode(sha256(convert_to('test-gateway-key', 'utf8')), 'hex'))
  on conflict (id) do update set key_hash = excluded.key_hash;
insert into init_ai.testers (user_id, daily_requests, note) values
  ('a2000000-0000-4000-8000-00000000000a', 1, 'synthetic tester'),
  ('c2000000-0000-4000-8000-00000000000c', null, 'switched off');
update init_ai.testers set enabled = false where user_id = 'c2000000-0000-4000-8000-00000000000c';
insert into chk select 'allowlist is on by default', (select require_allowlist and not paused from init_ai.access_policy);

set local role authenticated;
select set_config('request.headers', '{"x-init-ai-gateway":"test-gateway-key"}', true);

-- Not enrolled: refused before any counter moves, whatever the client sends.
select set_config('request.jwt.claim.sub', 'b2000000-0000-4000-8000-00000000000b', true);
insert into chk select 'not enrolled is refused', public.ai_reserve(100, 40, 20000, 5000000) = 'not_enrolled';
insert into chk select 'a refusal reserves nothing', (select count(*) from public.ai_usage_daily) = 0;
insert into chk select 'ai_access tells the person', public.ai_access() = 'not_enrolled';
do $$ begin
  begin
    insert into init_ai.testers (user_id) values ('b2000000-0000-4000-8000-00000000000b');
    insert into chk values ('nobody can enrol themselves', false);
  exception when insufficient_privilege then
    insert into chk values ('nobody can enrol themselves', true);
  end;
  begin
    perform 1 from init_ai.testers;
    insert into chk values ('the tester list is private', false);
  exception when insufficient_privilege then
    insert into chk values ('the tester list is private', true);
  end;
  begin
    update init_ai.access_policy set require_allowlist = false;
    insert into chk values ('the policy cannot be changed through the API', false);
  exception when insufficient_privilege then
    insert into chk values ('the policy cannot be changed through the API', true);
  end;
end $$;

-- Switched off: refused like someone not enrolled.
select set_config('request.jwt.claim.sub', 'c2000000-0000-4000-8000-00000000000c', true);
insert into chk select 'a switched-off tester is refused', public.ai_reserve(100, 40, 20000, 5000000) = 'not_enrolled';

-- Tester: allowed, with their own lower limit (1), never above the gateway's.
select set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
insert into chk select 'ai_access says allowed', public.ai_access() = 'allowed';
insert into chk select 'tester reserved', public.ai_reserve(100, 40, 20000, 5000000) = 'ok';
insert into chk select 'tester own limit applies', public.ai_reserve(100, 40, 20000, 5000000) = 'user_requests';

-- Emergency pause: everyone refused at once, no redeploy.
reset role;
update init_ai.access_policy set paused = true;
set local role authenticated;
select set_config('request.headers', '{"x-init-ai-gateway":"test-gateway-key"}', true);
select set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
insert into chk select 'pause refuses testers', public.ai_reserve(100, 40, 20000, 5000000) = 'paused';
insert into chk select 'ai_access says paused', public.ai_access() = 'paused';

-- Allowlist off (later, for everyone): a person who isn't enrolled is allowed.
reset role;
update init_ai.access_policy set paused = false, require_allowlist = false;
set local role authenticated;
select set_config('request.headers', '{"x-init-ai-gateway":"test-gateway-key"}', true);
select set_config('request.jwt.claim.sub', 'b2000000-0000-4000-8000-00000000000b', true);
insert into chk select 'without the allowlist everyone may', public.ai_reserve(100, 40, 20000, 5000000) = 'ok';
select set_config('request.headers', '', true);
reset role;

-- Account deletion removes the tester row.
delete from auth.users where id = 'a2000000-0000-4000-8000-00000000000a';
insert into chk select 'deletion removes the tester row',
  not exists (select 1 from init_ai.testers where user_id = 'a2000000-0000-4000-8000-00000000000a');

do $$
declare bad text;
begin
  select string_agg(name, E'\n  ') into bad from chk where ok is not true;
  if bad is not null then
    raise exception E'ai_alpha_access FAILED:\n  %', bad;
  end if;
  raise notice 'ai_alpha_access: % checks, all passed', (select count(*) from chk);
end;
$$;

rollback;
\echo 'ai_alpha_access: all checks passed'
