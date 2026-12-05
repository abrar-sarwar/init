-- InIt AI: ai_settle takes row locks in the same order as ai_reserve.
--
-- ai_reserve locks init_ai.global_daily and then the person's public.ai_usage_daily row; ai_settle (0031) updated
-- them in the opposite order, so two requests settling and reserving at the same moment could deadlock. Postgres then
-- aborted one of them (the person saw an error; spend stayed within the budget because the reservation was kept).
-- Found by the concurrency check in scripts/ai-e2e-local.mjs; see docs/ai/e2e-verification.md. Same signature,
-- same grants; only the order of the two updates changes.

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
  -- Same lock order as ai_reserve (the global day row, then the person's row).
  update init_ai.global_daily set cost_micros = greatest(0, cost_micros + delta) where day = today;
  update public.ai_usage_daily set cost_micros = greatest(0, cost_micros + delta) where user_id = me and day = today;
  insert into public.ai_usage_events (user_id, task, provider, model, prompt_version, outcome, input_tokens, output_tokens, cost_micros, latency_ms)
  values (me, p_task, p_provider, p_model, p_prompt_version, p_outcome, p_input_tokens, p_output_tokens, p_cost_micros, greatest(0, p_latency_ms));
end $$;
revoke execute on function public.ai_settle(bigint, text, text, text, text, text, integer, integer, bigint, integer) from public, anon;
grant execute on function public.ai_settle(bigint, text, text, text, text, text, integer, integer, bigint, integer) to authenticated;
