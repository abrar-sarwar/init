-- 0043: friends-beta feedback and diagnostics (crash, hang and handled-error reports).
--
-- Why: once friends use InIt on their own phones, the owner needs to learn about crashes and problems without having
-- the phone. The app sends:
--   * feedback the person writes in Profile > Send feedback (with an optional screenshot), and
--   * diagnostics: MetricKit crash/hang reports (Apple's JSON: call stacks, no personal data) and short labels for
--     handled failures (goal sync, sign-in). Never messages, emails, tokens, goal content or Health data.
-- Each row carries app version, build, iOS version and device model (shown to the person before sending feedback).
--
-- Insert-only for the sender. Nobody can read reports through the API, including the sender; the owner reads them
-- in the Supabase dashboard (Table editor, or SQL: `select * from public.beta_feedback order by created_at desc`).
--
-- Additive only. Rollback: drop the two tables, the bucket's policies and the bucket (after exporting what's useful).

create table if not exists public.beta_feedback (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind text not null
    constraint beta_feedback_kind_check check (kind in ('bug', 'idea', 'confusing', 'experience')),
  message text not null
    constraint beta_feedback_message_length check (char_length(message) between 1 and 4000),
  app_version text not null constraint beta_feedback_app_version_length check (char_length(app_version) <= 32),
  build text not null constraint beta_feedback_build_length check (char_length(build) <= 32),
  os_version text not null constraint beta_feedback_os_version_length check (char_length(os_version) <= 64),
  device_model text not null constraint beta_feedback_device_model_length check (char_length(device_model) <= 64),
  screenshot_path text constraint beta_feedback_screenshot_path_length check (char_length(screenshot_path) <= 200),
  created_at timestamptz not null default now()
);

create index if not exists beta_feedback_created_idx on public.beta_feedback (created_at desc);

create table if not exists public.beta_diagnostics (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind text not null constraint beta_diagnostics_kind_check check (kind in ('crash', 'hang', 'error')),
  area text not null constraint beta_diagnostics_area_length check (char_length(area) between 1 and 64),
  detail text not null constraint beta_diagnostics_detail_size check (octet_length(detail) <= 200000),
  app_version text not null constraint beta_diagnostics_app_version_length check (char_length(app_version) <= 32),
  build text not null constraint beta_diagnostics_build_length check (char_length(build) <= 32),
  os_version text not null constraint beta_diagnostics_os_version_length check (char_length(os_version) <= 64),
  device_model text not null constraint beta_diagnostics_device_model_length check (char_length(device_model) <= 64),
  occurred_at timestamptz not null,
  created_at timestamptz not null default now()
);

create index if not exists beta_diagnostics_created_idx on public.beta_diagnostics (created_at desc);

-- Abuse control: per-user daily caps (a crash loop or a script can't fill the database).
-- security definer: senders can't read these tables, but the cap has to count their rows.
create or replace function public.cap_beta_reports()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  recent bigint;
begin
  if tg_table_name = 'beta_feedback' then
    select count(*) into recent from public.beta_feedback
      where user_id = new.user_id and created_at > now() - interval '1 day';
    if recent >= 30 then
      raise exception 'feedback limit reached for today' using errcode = 'P0001';
    end if;
  else
    select count(*) into recent from public.beta_diagnostics
      where user_id = new.user_id and created_at > now() - interval '1 day';
    if recent >= 200 then
      raise exception 'diagnostics limit reached for today' using errcode = 'P0001';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.cap_beta_reports() from public, anon, authenticated;

drop trigger if exists beta_feedback_cap on public.beta_feedback;
create trigger beta_feedback_cap before insert on public.beta_feedback
  for each row execute function public.cap_beta_reports();
drop trigger if exists beta_diagnostics_cap on public.beta_diagnostics;
create trigger beta_diagnostics_cap before insert on public.beta_diagnostics
  for each row execute function public.cap_beta_reports();

alter table public.beta_feedback enable row level security;
alter table public.beta_diagnostics enable row level security;

revoke all on table public.beta_feedback from public, anon, authenticated;
revoke all on table public.beta_diagnostics from public, anon, authenticated;
grant insert on table public.beta_feedback to authenticated;
grant insert on table public.beta_diagnostics to authenticated;

drop policy if exists "beta_feedback: sender inserts own" on public.beta_feedback;
create policy "beta_feedback: sender inserts own" on public.beta_feedback
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and (screenshot_path is null or screenshot_path like ((select auth.uid())::text || '/%'))
  );

drop policy if exists "beta_diagnostics: sender inserts own" on public.beta_diagnostics;
create policy "beta_diagnostics: sender inserts own" on public.beta_diagnostics
  for insert to authenticated
  with check (user_id = (select auth.uid()));

-- Screenshots: a private bucket; each person can only add files to their own folder. Nobody reads through the API.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('beta-feedback', 'beta-feedback', false, 3145728, array['image/jpeg', 'image/png'])
on conflict (id) do update
  set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "beta-feedback: sender uploads to own folder" on storage.objects;
create policy "beta-feedback: sender uploads to own folder" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'beta-feedback'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );
