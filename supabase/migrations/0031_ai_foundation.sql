-- InIt AI foundation (ADR 0033, docs/ai/architecture.md). Additive.
--
--   public.ai_settings          the person's AI consent switches. Owner only. Off by default (no row = off).
--   public.ai_memories          things Milo may remember, each approved by the person. Owner only.
--   public.ai_usage_daily       the person's own daily request and spend counters. Owner can read; writes only via ai_reserve.
--   public.ai_usage_events      one row per AI request: task, model, tokens, cost, outcome. NEVER the message or reply text.
--   public.ai_response_cache    the person's own cached AI answers (daily check-in, retried request ids). Owner only.
--   init_ai.global_daily        everyone's spend per day, for the global brake. No API access.
--   init_ai.gateway_key         a shared secret the AI gateway sends as a header, so only the gateway can reserve and
--                               settle usage. No API access. Set by the operator (docs/ai/gemini-setup.md).
--
-- The gateway calls the database AS THE PERSON (their JWT), never with an elevated key, so row-level security applies to
-- every read and write it makes. Every table references auth.users ON DELETE CASCADE, so deleting an account (0025)
-- deletes all of that person's AI data. **Not applied to any hosted database.**

create schema if not exists init_ai;
revoke all on schema init_ai from public, anon, authenticated;

create table if not exists init_ai.global_daily (
  day date primary key,
  requests integer not null default 0 check (requests >= 0),
  cost_micros bigint not null default 0 check (cost_micros >= 0)
);

create table if not exists init_ai.gateway_key (
  id boolean primary key default true check (id),
  key_hash text not null check (length(key_hash) = 64)
);
alter table init_ai.global_daily enable row level security;
alter table init_ai.gateway_key enable row level security;
revoke all on all tables in schema init_ai from public, anon, authenticated;

-- MARK: Consent

create table public.ai_settings (
  user_id uuid primary key references auth.users (id) on delete cascade default auth.uid(),
  -- Consent to send minimised context to an external AI provider. Required for every AI task.
  external_processing boolean not null default false,
  -- Consent for Milo to use saved memories in replies.
  memory_enabled boolean not null default false,
  -- Health-derived context for external processing. Held false by the CHECK until its use is cleared
  -- (Apple guideline 5.1.3, provider terms); see docs/ai/privacy-and-security.md.
  health_context boolean not null default false check (health_context = false),
  accountability_style text not null default 'balanced' check (accountability_style in ('gentle', 'balanced', 'direct')),
  consent_version text not null default 'ai-consent.v1' check (length(consent_version) <= 40),
  updated_at timestamptz not null default now()
);
alter table public.ai_settings enable row level security;
revoke all on table public.ai_settings from public, anon, authenticated;
grant select, insert, update, delete on table public.ai_settings to authenticated;
create policy "ai_settings: owner reads" on public.ai_settings for select to authenticated using (user_id = (select auth.uid()));
create policy "ai_settings: owner inserts" on public.ai_settings for insert to authenticated with check (user_id = (select auth.uid()));
create policy "ai_settings: owner updates" on public.ai_settings for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "ai_settings: owner deletes" on public.ai_settings for delete to authenticated using (user_id = (select auth.uid()));

-- MARK: Memory

create table public.ai_memories (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade default auth.uid(),
  -- preference: something the person told Milo; pattern: derived on device from their own history;
  -- goal_context: about a current goal; long_term: anything else the person chose to keep.
  kind text not null check (kind in ('preference', 'pattern', 'goal_context', 'long_term')),
  content text not null check (length(btrim(content)) between 1 and 160),
  source text not null check (source in ('user_stated', 'user_edited', 'derived_on_device')),
  confidence real check (confidence is null or (confidence >= 0 and confidence <= 1)),
  -- Only 'approved' memories are ever used. Proposed memories wait for the person.
  consent_status text not null default 'proposed' check (consent_status in ('proposed', 'approved')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  expires_at timestamptz
);
create index if not exists ai_memories_owner on public.ai_memories (user_id, consent_status);
alter table public.ai_memories enable row level security;
revoke all on table public.ai_memories from public, anon, authenticated;
grant select, insert, update, delete on table public.ai_memories to authenticated;
create policy "ai_memories: owner reads" on public.ai_memories for select to authenticated using (user_id = (select auth.uid()));
create policy "ai_memories: owner inserts" on public.ai_memories for insert to authenticated with check (user_id = (select auth.uid()));
create policy "ai_memories: owner updates" on public.ai_memories for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "ai_memories: owner deletes" on public.ai_memories for delete to authenticated using (user_id = (select auth.uid()));

-- A memory may not be inserted for anyone else, nor moved to another owner.
create or replace function public.guard_ai_memory_owner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.user_id <> old.user_id then
    raise exception 'a memory cannot change owner' using errcode = '42501';
  end if;
  new.updated_at := now();
  return new;
end $$;
revoke execute on function public.guard_ai_memory_owner() from public, anon, authenticated;
create trigger ai_memories_guard before insert or update on public.ai_memories for each row execute function public.guard_ai_memory_owner();

-- MARK: Usage

create table public.ai_usage_daily (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  requests integer not null default 0 check (requests >= 0),
  cost_micros bigint not null default 0 check (cost_micros >= 0),
  minute_bucket bigint not null default 0,
  minute_count integer not null default 0 check (minute_count >= 0),
  primary key (user_id, day)
);
alter table public.ai_usage_daily enable row level security;
revoke all on table public.ai_usage_daily from public, anon, authenticated;
grant select on table public.ai_usage_daily to authenticated;
create policy "ai_usage_daily: owner reads" on public.ai_usage_daily for select to authenticated using (user_id = (select auth.uid()));

create table public.ai_usage_events (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  task text not null check (task ~ '^[a-z_]+\.[a-z_]+$'),
  provider text not null check (length(provider) <= 40),
  model text not null check (length(model) <= 80),
  prompt_version text not null check (length(prompt_version) <= 80),
  outcome text not null check (length(outcome) <= 40),
  input_tokens integer not null check (input_tokens >= 0),
  output_tokens integer not null check (output_tokens >= 0),
  cost_micros bigint not null check (cost_micros >= 0),
  latency_ms integer not null check (latency_ms >= 0),
  created_at timestamptz not null default now()
);
create index if not exists ai_usage_events_owner on public.ai_usage_events (user_id, created_at desc);
create index if not exists ai_usage_events_task on public.ai_usage_events (created_at, task);
alter table public.ai_usage_events enable row level security;
revoke all on table public.ai_usage_events from public, anon, authenticated;
grant select on table public.ai_usage_events to authenticated;
create policy "ai_usage_events: owner reads" on public.ai_usage_events for select to authenticated using (user_id = (select auth.uid()));

create table public.ai_response_cache (
  user_id uuid not null references auth.users (id) on delete cascade default auth.uid(),
  cache_key text not null check (length(cache_key) <= 120),
  body jsonb not null check (pg_column_size(body) <= 8192),
  expires_at timestamptz not null,
  primary key (user_id, cache_key)
);
alter table public.ai_response_cache enable row level security;
revoke all on table public.ai_response_cache from public, anon, authenticated;
grant select, insert, update, delete on table public.ai_response_cache to authenticated;
create policy "ai_response_cache: owner reads" on public.ai_response_cache for select to authenticated using (user_id = (select auth.uid()));
create policy "ai_response_cache: owner inserts" on public.ai_response_cache for insert to authenticated with check (user_id = (select auth.uid()));
create policy "ai_response_cache: owner updates" on public.ai_response_cache for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "ai_response_cache: owner deletes" on public.ai_response_cache for delete to authenticated using (user_id = (select auth.uid()));

-- MARK: Gateway-only functions

-- True when the current PostgREST request carries the gateway's header. The key itself is never stored, only its SHA-256.
create or replace function init_ai.is_gateway()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from init_ai.gateway_key k
    where k.key_hash = encode(sha256(convert_to(coalesce(
      (nullif(current_setting('request.headers', true), '')::json ->> 'x-init-ai-gateway'), ''), 'utf8')), 'hex')
  )
$$;
revoke execute on function init_ai.is_gateway() from public, anon, authenticated;

-- Reserves one request for the calling person, charging an estimate against their and everyone's daily budget.
-- Returns 'ok', 'user_requests', 'user_burst', 'user_budget' or 'global_budget'. Atomic under concurrency.
create or replace function public.ai_reserve(
  p_estimate_micros bigint,
  p_user_daily_requests integer,
  p_user_daily_cost_micros bigint,
  p_global_daily_cost_micros bigint,
  p_burst_per_minute integer default 6
)
returns text language plpgsql security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  today date := (now() at time zone 'utc')::date;
  this_minute bigint := floor(extract(epoch from now()) / 60);
  mine public.ai_usage_daily;
  everyone init_ai.global_daily;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if not init_ai.is_gateway() then raise exception 'gateway only' using errcode = '42501'; end if;
  if p_estimate_micros < 0 then raise exception 'negative estimate' using errcode = '22023'; end if;

  insert into init_ai.global_daily (day) values (today) on conflict (day) do nothing;
  select * into everyone from init_ai.global_daily where day = today for update;
  insert into public.ai_usage_daily (user_id, day) values (me, today) on conflict (user_id, day) do nothing;
  select * into mine from public.ai_usage_daily where user_id = me and day = today for update;

  if everyone.cost_micros + p_estimate_micros > p_global_daily_cost_micros then return 'global_budget'; end if;
  if mine.requests >= p_user_daily_requests then return 'user_requests'; end if;
  if mine.minute_bucket = this_minute and mine.minute_count >= p_burst_per_minute then return 'user_burst'; end if;
  if mine.cost_micros + p_estimate_micros > p_user_daily_cost_micros then return 'user_budget'; end if;

  update public.ai_usage_daily
     set requests = requests + 1,
         cost_micros = cost_micros + p_estimate_micros,
         minute_count = case when minute_bucket = this_minute then minute_count + 1 else 1 end,
         minute_bucket = this_minute
   where user_id = me and day = today;
  update init_ai.global_daily set requests = requests + 1, cost_micros = cost_micros + p_estimate_micros where day = today;
  return 'ok';
end $$;
revoke execute on function public.ai_reserve(bigint, integer, bigint, bigint, integer) from public, anon;
grant execute on function public.ai_reserve(bigint, integer, bigint, bigint, integer) to authenticated;

-- Replaces a reservation's estimate with the real cost and records the usage event (no text).
create or replace function public.ai_settle(
  p_reserved_micros bigint,
  p_task text,
  p_provider text,
  p_model text,
  p_prompt_version text,
  p_outcome text,
  p_input_tokens integer,
  p_output_tokens integer,
  p_cost_micros bigint,
  p_latency_ms integer
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  today date := (now() at time zone 'utc')::date;
  delta bigint := p_cost_micros - p_reserved_micros;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if not init_ai.is_gateway() then raise exception 'gateway only' using errcode = '42501'; end if;
  if p_reserved_micros < 0 or p_cost_micros < 0 then raise exception 'negative cost' using errcode = '22023'; end if;
  update public.ai_usage_daily set cost_micros = greatest(0, cost_micros + delta) where user_id = me and day = today;
  update init_ai.global_daily set cost_micros = greatest(0, cost_micros + delta) where day = today;
  insert into public.ai_usage_events (user_id, task, provider, model, prompt_version, outcome, input_tokens, output_tokens, cost_micros, latency_ms)
  values (me, p_task, p_provider, p_model, p_prompt_version, p_outcome, p_input_tokens, p_output_tokens, p_cost_micros, greatest(0, p_latency_ms));
end $$;
revoke execute on function public.ai_settle(bigint, text, text, text, text, text, integer, integer, bigint, integer) from public, anon;
grant execute on function public.ai_settle(bigint, text, text, text, text, text, integer, integer, bigint, integer) to authenticated;

-- Operator view of spend by day and task (no person, no text). Read with the SQL editor; not exposed to the API.
create or replace view init_ai.usage_by_day_and_task as
  select (created_at at time zone 'utc')::date as day, task, model, count(*) as requests,
         sum(input_tokens) as input_tokens, sum(output_tokens) as output_tokens, sum(cost_micros) / 1e6 as cost_usd,
         round(avg(latency_ms)) as avg_latency_ms,
         count(*) filter (where outcome <> 'ok') as failures
    from public.ai_usage_events
   group by 1, 2, 3;
revoke all on init_ai.usage_by_day_and_task from public, anon, authenticated;
