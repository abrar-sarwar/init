-- AI foundation (migration 0031): owner-only AI data, gateway-only usage accounting, limits, and account deletion.
-- Run on a disposable local database only (scripts/db-test.sh).
begin;

create temp table chk (name text, ok boolean);
grant all on chk to authenticated;

insert into auth.users (id) values
  ('a1000000-0000-4000-8000-00000000000a'),
  ('b1000000-0000-4000-8000-00000000000b');
-- The gateway's key is 'test-gateway-key'; only its hash is stored.
insert into init_ai.gateway_key (key_hash) values (encode(sha256(convert_to('test-gateway-key', 'utf8')), 'hex'));
-- Since 0044 only allowlisted testers may use InIt AI; both people here are testers (0044's own test covers the rest).
insert into init_ai.testers (user_id) values ('a1000000-0000-4000-8000-00000000000a'), ('b1000000-0000-4000-8000-00000000000b')
  on conflict do nothing;

-- A and B each set their consent and save a memory, as themselves.
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-00000000000a', true);
insert into public.ai_settings (external_processing, memory_enabled) values (true, true);
insert into public.ai_memories (kind, content, source, consent_status) values ('preference', 'Prefers evening workouts', 'user_stated', 'approved');
select set_config('request.jwt.claim.sub', 'b1000000-0000-4000-8000-00000000000b', true);
insert into public.ai_settings (external_processing) values (true);
insert into public.ai_memories (kind, content, source) values ('preference', 'B private memory', 'user_stated');

-- B cannot read, change or delete A's rows.
insert into chk select 'B sees only their own settings', (select count(*) from public.ai_settings) = 1;
insert into chk select 'B sees only their own memories', (select count(*) from public.ai_memories where content = 'Prefers evening workouts') = 0;
update public.ai_memories set content = 'hijacked' where content = 'Prefers evening workouts';
delete from public.ai_settings where user_id = 'a1000000-0000-4000-8000-00000000000a';
do $$ begin
  begin
    insert into public.ai_memories (user_id, kind, content, source) values ('a1000000-0000-4000-8000-00000000000a', 'preference', 'planted', 'user_stated');
    insert into chk values ('B cannot write a memory for A', false);
  exception when insufficient_privilege or check_violation then
    insert into chk values ('B cannot write a memory for A', true);
  end;
  begin
    update public.ai_settings set health_context = true;
    insert into chk values ('health context stays off', false);
  exception when check_violation then
    insert into chk values ('health context stays off', true);
  end;
  -- Usage can only be reserved through the gateway (its header), never by calling the function from the app.
  begin
    perform public.ai_reserve(100, 40, 20000, 5000000);
    insert into chk values ('ai_reserve refuses a direct call', false);
  exception when insufficient_privilege then
    insert into chk values ('ai_reserve refuses a direct call', true);
  end;
  begin
    perform public.ai_settle(0, 'milo.chat', 'mock', 'm', 'v', 'ok', 1, 1, 0, 1);
    insert into chk values ('ai_settle refuses a direct call', false);
  exception when insufficient_privilege then
    insert into chk values ('ai_settle refuses a direct call', true);
  end;
  begin
    insert into public.ai_usage_events (user_id, task, provider, model, prompt_version, outcome, input_tokens, output_tokens, cost_micros, latency_ms)
    values ('b1000000-0000-4000-8000-00000000000b', 'milo.chat', 'x', 'x', 'x', 'ok', 0, 0, 0, 0);
    insert into chk values ('usage events are not writable directly', false);
  exception when insufficient_privilege then
    insert into chk values ('usage events are not writable directly', true);
  end;
  begin
    perform 1 from init_ai.global_daily;
    insert into chk values ('global counters are private', false);
  exception when insufficient_privilege then
    insert into chk values ('global counters are private', true);
  end;
end $$;

-- With the gateway header, A's requests are reserved and limited.
select set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-00000000000a', true);
select set_config('request.headers', '{"x-init-ai-gateway":"wrong-key"}', true);
do $$ begin
  begin
    perform public.ai_reserve(100, 40, 20000, 5000000);
    insert into chk values ('a wrong gateway key is refused', false);
  exception when insufficient_privilege then
    insert into chk values ('a wrong gateway key is refused', true);
  end;
end $$;
select set_config('request.headers', '{"x-init-ai-gateway":"test-gateway-key"}', true);
insert into chk select 'reserve ok', public.ai_reserve(100, 2, 20000, 5000000) = 'ok';
insert into chk select 'reserve ok again', public.ai_reserve(100, 2, 20000, 5000000) = 'ok';
insert into chk select 'daily request limit', public.ai_reserve(100, 2, 20000, 5000000) = 'user_requests';
insert into chk select 'user budget', public.ai_reserve(30000, 40, 20000, 5000000) = 'user_budget';
insert into chk select 'global budget', public.ai_reserve(100, 40, 20000, 150) = 'global_budget';
select public.ai_settle(100, 'milo.chat', 'mock', 'mock-model', 'milo-base.v1+milo.chat.v1', 'ok', 120, 30, 111, 250);
insert into chk select 'settle records an event for the caller', (select count(*) from public.ai_usage_events where cost_micros = 111) = 1;
insert into chk select 'settle adjusts the estimate', (select cost_micros from public.ai_usage_daily) = 211;
select set_config('request.jwt.claim.sub', 'b1000000-0000-4000-8000-00000000000b', true);
insert into chk select 'B cannot see A usage', (select count(*) from public.ai_usage_events) = 0 and (select count(*) from public.ai_usage_daily) = 0;
select set_config('request.headers', '', true);
reset role;

insert into chk select 'A memory untouched by B', (select content from public.ai_memories where user_id = 'a1000000-0000-4000-8000-00000000000a') = 'Prefers evening workouts';
insert into chk select 'A settings untouched by B', exists (select 1 from public.ai_settings where user_id = 'a1000000-0000-4000-8000-00000000000a');
insert into chk select 'usage events hold no text columns',
  not exists (select 1 from information_schema.columns where table_name = 'ai_usage_events' and column_name in ('message', 'reply', 'prompt', 'content', 'text'));

-- Account deletion takes every AI row with it.
delete from auth.users where id = 'a1000000-0000-4000-8000-00000000000a';
insert into chk select 'deletion removes AI settings, memories, usage and cache',
  not exists (select 1 from public.ai_settings where user_id = 'a1000000-0000-4000-8000-00000000000a')
  and not exists (select 1 from public.ai_memories where user_id = 'a1000000-0000-4000-8000-00000000000a')
  and not exists (select 1 from public.ai_usage_events where user_id = 'a1000000-0000-4000-8000-00000000000a')
  and not exists (select 1 from public.ai_usage_daily where user_id = 'a1000000-0000-4000-8000-00000000000a');
insert into chk select 'global counters keep no person', not exists (
  select 1 from information_schema.columns where table_schema = 'init_ai' and table_name = 'global_daily' and column_name like '%user%');

do $$
declare bad text;
begin
  select string_agg(name, E'\n  ') into bad from chk where ok is not true;
  if bad is not null then
    raise exception E'ai_foundation FAILED:\n  %', bad;
  end if;
  raise notice 'ai_foundation: % checks, all passed', (select count(*) from chk);
end;
$$;

rollback;
\echo 'ai_foundation: all checks passed'
