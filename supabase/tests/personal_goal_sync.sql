-- Personal goal sync (migration 0041): each person reads and writes only their own goal and check-in documents,
-- HealthKit readings are refused, deletions are tombstones (no delete grant). Runs as `authenticated` with the given
-- user as JWT subject. Disposable local database only; everything rolls back.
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

create or replace function public._err(stmt text) returns text language plpgsql as $$
begin execute stmt; return null; exception when others then return sqlerrm; end $$;

insert into auth.users (id) values
  ('a1000000-0041-4000-8000-000000000001'), ('a2000000-0041-4000-8000-000000000002');

do $$
declare
  ana constant uuid := 'a1000000-0041-4000-8000-000000000001';
  ben constant uuid := 'a2000000-0041-4000-8000-000000000002';
  g constant uuid := 'b0000000-0041-4000-8000-000000000001';
begin
  perform public._as(ana);
  insert into public.personal_goal_documents (owner_id, goal_id, payload)
    values (ana, g, '{"title":"Gym"}');
  insert into public.personal_progress_documents (owner_id, entry_id, goal_id, payload)
    values (ana, 'c0000000-0041-4000-8000-000000000001', g, '{"source":{"manual":{}},"value":1}');
  perform public._ok((select count(*) from public.personal_goal_documents) = 1, 'owner writes and reads their goal');

  -- Upsert is idempotent (a retry after a lost response).
  insert into public.personal_goal_documents (owner_id, goal_id, payload) values (ana, g, '{"title":"Gym 2"}')
    on conflict (owner_id, goal_id) do update set payload = excluded.payload;
  perform public._ok((select payload from public.personal_goal_documents where goal_id = g) = '{"title":"Gym 2"}',
    'a repeated upsert updates in place');

  perform public._ok(public._err($q$insert into public.personal_progress_documents (owner_id, entry_id, goal_id, payload)
    values ('a1000000-0041-4000-8000-000000000001', 'c0000000-0041-4000-8000-000000000002',
            'b0000000-0041-4000-8000-000000000001', '{"source":{"healthKit":{}},"value":9000}')$q$) is not null,
    'a HealthKit reading is refused');
  perform public._ok(public._err($q$insert into public.personal_progress_documents (owner_id, entry_id, goal_id, payload)
    values ('a1000000-0041-4000-8000-000000000001', 'c0000000-0041-4000-8000-000000000003',
            'b0000000-0041-4000-8000-000000000001', '{"source":{"manual":{}},"note":"\"healthKit\""}')$q$) is null,
    'a manual note that mentions healthKit is accepted');

  perform public._ok(public._err($q$insert into public.personal_goal_documents (owner_id, goal_id, payload)
    values ('a2000000-0041-4000-8000-000000000002', 'b0000000-0041-4000-8000-000000000009', '{}')$q$) is not null,
    'nobody writes a document as someone else');

  perform public._ok(public._err($q$delete from public.personal_goal_documents$q$) is not null,
    'there is no delete: deletions are tombstones');
  update public.personal_goal_documents set deleted = true where goal_id = g;
  perform public._ok((select deleted from public.personal_goal_documents where goal_id = g), 'owner marks a tombstone');
  reset role;

  perform public._as(ben);
  perform public._ok((select count(*) from public.personal_goal_documents) = 0, 'another account sees no goals');
  perform public._ok((select count(*) from public.personal_progress_documents) = 0, 'another account sees no check-ins');
  update public.personal_goal_documents set payload = '{"title":"hijacked"}' where goal_id = g;
  reset role;
  perform public._ok((select payload from public.personal_goal_documents where goal_id = g) = '{"title":"Gym 2"}',
    'another account cannot change the owner''s goal');

  perform set_config('role', 'anon', true);
  perform public._ok(public._err('select count(*) from public.personal_goal_documents') is not null,
    'signed-out clients cannot read anything');
  reset role;

  delete from auth.users where id = ana;
  perform public._ok((select count(*) from public.personal_goal_documents where owner_id = ana) = 0
    and (select count(*) from public.personal_progress_documents where owner_id = ana) = 0,
    'deleting the account removes every document');
end $$;

rollback;
