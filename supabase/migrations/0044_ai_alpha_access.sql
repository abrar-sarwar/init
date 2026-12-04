-- InIt AI friends-only alpha controls (ADR 0040, docs/ai/alpha-controls.md). Additive; 0031 and 0040 are unchanged
-- except that public.ai_reserve is replaced with the same signature and grants.
--
--   init_ai.testers         who may use InIt AI while the allowlist is on, with an optional lower daily request limit
--                           per person and a per-person switch. No API access: the owner edits it in the SQL editor.
--   init_ai.access_policy   one row: require_allowlist (default ON) and paused (an emergency stop that needs no
--                           redeploy). No API access.
--   public.ai_access()      the signed-in person's own status ('allowed', 'not_enrolled', 'paused'), so the app can
--                           say so. Display only: the gateway's ai_reserve is what enforces it.
--
-- Enforcement is on the server, inside ai_reserve, which only the gateway can call and which runs before any provider
-- call. A modified app, a client-side flag or a forged user id can't get around it: the person is auth.uid() from the
-- verified JWT. Rows reference auth.users ON DELETE CASCADE (account deletion removes them).
-- **Not applied to any hosted database.**

create table if not exists init_ai.testers (
  user_id uuid primary key references auth.users (id) on delete cascade,
  enabled boolean not null default true,
  -- NULL = the gateway's AI_USER_DAILY_REQUESTS. Can only lower it, never raise it above the gateway's limit.
  daily_requests integer check (daily_requests is null or daily_requests between 0 and 200),
  note text check (note is null or length(note) <= 120),
  added_at timestamptz not null default now()
);

create table if not exists init_ai.access_policy (
  id boolean primary key default true check (id),
  require_allowlist boolean not null default true,
  paused boolean not null default false,
  updated_at timestamptz not null default now()
);
insert into init_ai.access_policy (id) values (true) on conflict (id) do nothing;

alter table init_ai.testers enable row level security;
alter table init_ai.access_policy enable row level security;
revoke all on init_ai.testers, init_ai.access_policy from public, anon, authenticated;

-- The person's own status. Says nothing about anyone else.
create or replace function init_ai.access_for(p_user uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when coalesce((select paused from init_ai.access_policy where id), false) then 'paused'
    when not coalesce((select require_allowlist from init_ai.access_policy where id), true) then 'allowed'
    when exists (select 1 from init_ai.testers t where t.user_id = p_user and t.enabled) then 'allowed'
    else 'not_enrolled'
  end
$$;
revoke execute on function init_ai.access_for(uuid) from public, anon, authenticated;

create or replace function public.ai_access()
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  return init_ai.access_for(me);
end $$;
revoke execute on function public.ai_access() from public, anon;
grant execute on function public.ai_access() to authenticated;

-- 0031's ai_reserve plus the access check (before any counter is touched) and a tester's own lower limit.
-- New outcomes: 'not_enrolled', 'paused'. Locks are taken in the same order as before (global, then the person's).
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
  access text;
  limit_requests integer := p_user_daily_requests;
  mine public.ai_usage_daily;
  everyone init_ai.global_daily;
begin
  if me is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if not init_ai.is_gateway() then raise exception 'gateway only' using errcode = '42501'; end if;
  if p_estimate_micros < 0 then raise exception 'negative estimate' using errcode = '22023'; end if;

  access := init_ai.access_for(me);
  if access <> 'allowed' then return access; end if;
  select least(p_user_daily_requests, coalesce(t.daily_requests, p_user_daily_requests)) into limit_requests
    from init_ai.testers t where t.user_id = me;
  limit_requests := coalesce(limit_requests, p_user_daily_requests);

  insert into init_ai.global_daily (day) values (today) on conflict (day) do nothing;
  select * into everyone from init_ai.global_daily where day = today for update;
  insert into public.ai_usage_daily (user_id, day) values (me, today) on conflict (user_id, day) do nothing;
  select * into mine from public.ai_usage_daily where user_id = me and day = today for update;

  if everyone.cost_micros + p_estimate_micros > p_global_daily_cost_micros then return 'global_budget'; end if;
  if mine.requests >= limit_requests then return 'user_requests'; end if;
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
