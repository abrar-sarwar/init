-- 0041: personal goals and check-ins kept on the server for their owner only (ADR 0039, friends beta).
--
-- Why: until now a person's goals and check-in history lived only on their phone. Deleting the app, a new phone
-- or a second device lost them for good. The app keeps the phone as the working copy (it works offline) and
-- copies each goal and each check-in here, whole, as the app's own JSON. A new phone reads them back.
--
-- What is NOT here: HealthKit readings (the app never sends them; a new phone reads them from Health again), and
-- nothing in these tables is visible to anyone but the owner. Sharing still goes through goal signals,
-- commitments and circles. The older `goals` / `progress_entries` tables (0001) are untouched and unused by
-- this path.
--
-- Additive only: two new tables, their policies and grants. No existing table, row or policy changes.
-- Rollback: `drop table if exists public.personal_progress_documents; drop table if exists
-- public.personal_goal_documents;` (loses only the server copies; every phone keeps its own working copy).

create table if not exists public.personal_goal_documents (
  owner_id uuid not null references auth.users (id) on delete cascade,
  goal_id uuid not null,
  -- The app's Goal, encoded by the app. Opaque to the server.
  payload text not null
    constraint personal_goal_documents_payload_size check (octet_length(payload) <= 65536),
  -- A tombstone: the goal was deleted on one of the owner's phones; the others remove it too.
  deleted boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, goal_id)
);

create table if not exists public.personal_progress_documents (
  owner_id uuid not null references auth.users (id) on delete cascade,
  entry_id uuid not null,
  goal_id uuid not null,
  -- The app's ProgressEntry (never a HealthKit reading), encoded by the app.
  payload text not null
    constraint personal_progress_documents_payload_size check (octet_length(payload) <= 8192),
  deleted boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, entry_id)
);

create index if not exists personal_progress_documents_goal_idx
  on public.personal_progress_documents (owner_id, goal_id);

-- Defence in depth: the app filters HealthKit readings out before sending; refuse any that slip through.
-- ProgressSource encodes HealthKit as "source": {"healthKit": {}} in the app's JSON.
alter table public.personal_progress_documents
  drop constraint if exists personal_progress_documents_no_health;
alter table public.personal_progress_documents
  add constraint personal_progress_documents_no_health
  check (deleted or not coalesce((payload::jsonb -> 'source') ? 'healthKit', false));

create or replace function public.touch_personal_document()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

revoke all on function public.touch_personal_document() from public, anon, authenticated;

drop trigger if exists personal_goal_documents_touch on public.personal_goal_documents;
create trigger personal_goal_documents_touch
  before update on public.personal_goal_documents
  for each row execute function public.touch_personal_document();

drop trigger if exists personal_progress_documents_touch on public.personal_progress_documents;
create trigger personal_progress_documents_touch
  before update on public.personal_progress_documents
  for each row execute function public.touch_personal_document();

-- Caps per owner, so one account can't fill the database (abuse control, not a product limit).
create or replace function public.cap_personal_documents()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  existing bigint;
begin
  if tg_table_name = 'personal_goal_documents' then
    select count(*) into existing from public.personal_goal_documents where owner_id = new.owner_id;
    if existing >= 2000 then
      raise exception 'personal goal limit reached' using errcode = 'P0001';
    end if;
  else
    select count(*) into existing from public.personal_progress_documents where owner_id = new.owner_id;
    if existing >= 200000 then
      raise exception 'personal check-in limit reached' using errcode = 'P0001';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.cap_personal_documents() from public, anon, authenticated;

drop trigger if exists personal_goal_documents_cap on public.personal_goal_documents;
create trigger personal_goal_documents_cap
  before insert on public.personal_goal_documents
  for each row execute function public.cap_personal_documents();

drop trigger if exists personal_progress_documents_cap on public.personal_progress_documents;
create trigger personal_progress_documents_cap
  before insert on public.personal_progress_documents
  for each row execute function public.cap_personal_documents();

-- Owner only, for every operation.
alter table public.personal_goal_documents enable row level security;
alter table public.personal_progress_documents enable row level security;

revoke all on table public.personal_goal_documents from public, anon, authenticated;
revoke all on table public.personal_progress_documents from public, anon, authenticated;
grant select, insert, update on table public.personal_goal_documents to authenticated;
grant select, insert, update on table public.personal_progress_documents to authenticated;

drop policy if exists "personal_goal_documents_owner_select" on public.personal_goal_documents;
create policy "personal_goal_documents_owner_select" on public.personal_goal_documents
  for select to authenticated using (owner_id = (select auth.uid()));
drop policy if exists "personal_goal_documents_owner_insert" on public.personal_goal_documents;
create policy "personal_goal_documents_owner_insert" on public.personal_goal_documents
  for insert to authenticated with check (owner_id = (select auth.uid()));
drop policy if exists "personal_goal_documents_owner_update" on public.personal_goal_documents;
create policy "personal_goal_documents_owner_update" on public.personal_goal_documents
  for update to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));

drop policy if exists "personal_progress_documents_owner_select" on public.personal_progress_documents;
create policy "personal_progress_documents_owner_select" on public.personal_progress_documents
  for select to authenticated using (owner_id = (select auth.uid()));
drop policy if exists "personal_progress_documents_owner_insert" on public.personal_progress_documents;
create policy "personal_progress_documents_owner_insert" on public.personal_progress_documents
  for insert to authenticated with check (owner_id = (select auth.uid()));
drop policy if exists "personal_progress_documents_owner_update" on public.personal_progress_documents;
create policy "personal_progress_documents_owner_update" on public.personal_progress_documents
  for update to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));

-- No delete grant: deletions are tombstones (deleted = true) so other phones learn about them. Account deletion
-- removes every row through `on delete cascade` from auth.users (0025).
