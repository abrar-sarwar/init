-- Beta feedback and diagnostics (migration 0043): insert-only for the sender, unreadable through the API, screenshots
-- only in the sender's own folder, daily caps. Disposable local database only; everything rolls back.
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

insert into auth.users (id) values ('d1000000-0043-4000-8000-000000000001'), ('d2000000-0043-4000-8000-000000000002');

do $$
declare
  ana constant uuid := 'd1000000-0043-4000-8000-000000000001';
  ben constant uuid := 'd2000000-0043-4000-8000-000000000002';
begin
  perform public._as(ana);
  perform public._ok(public._err($q$insert into public.beta_feedback (id, kind, message, app_version, build, os_version, device_model)
    values ('f0000000-0043-4000-8000-000000000001', 'bug', 'It crashed', '0.1.0', '7', 'iOS 18.2', 'iPhone15,3')$q$) is null,
    'a signed-in person sends feedback');
  perform public._ok(public._err($q$insert into public.beta_feedback (id, kind, message, app_version, build, os_version, device_model)
    values ('f0000000-0043-4000-8000-000000000001', 'bug', 'It crashed', '0.1.0', '7', 'iOS 18.2', 'iPhone15,3')
$q$) like '%duplicate key%',
    'a retried send with the same id is refused as a duplicate (the app counts that as sent), never stored twice');
  perform public._ok(public._err('select count(*) from public.beta_feedback') is not null,
    'the sender cannot read feedback back through the API');
  perform public._ok(public._err($q$insert into public.beta_feedback (id, user_id, kind, message, app_version, build, os_version, device_model)
    values ('f0000000-0043-4000-8000-000000000002', 'd2000000-0043-4000-8000-000000000002', 'idea', 'x', '0.1.0', '7', 'iOS', 'm')$q$) is not null,
    'nobody sends feedback as someone else');
  perform public._ok(public._err($q$insert into public.beta_feedback (id, kind, message, app_version, build, os_version, device_model, screenshot_path)
    values ('f0000000-0043-4000-8000-000000000003', 'bug', 'x', '0.1.0', '7', 'iOS', 'm', 'd2000000-0043-4000-8000-000000000002/a.jpg')$q$) is not null,
    'a screenshot path must be in the sender''s own folder');
  perform public._ok(public._err($q$insert into public.beta_feedback (id, kind, message, app_version, build, os_version, device_model)
    values ('f0000000-0043-4000-8000-000000000004', 'rant', 'x', '0.1.0', '7', 'iOS', 'm')$q$) is not null,
    'unknown kinds are refused');
  perform public._ok(public._err($q$insert into public.beta_diagnostics (id, kind, area, detail, app_version, build, os_version, device_model, occurred_at)
    values ('e0000000-0043-4000-8000-000000000001', 'crash', 'metrickit.crash', '{}', '0.1.0', '7', 'iOS', 'm', now())$q$) is null,
    'a crash report is accepted');
  perform public._ok(public._err('select count(*) from public.beta_diagnostics') is not null,
    'diagnostics cannot be read through the API');
  perform public._ok(public._err($q$insert into storage.objects (bucket_id, name, owner) values
    ('beta-feedback', 'd2000000-0043-4000-8000-000000000002/x.jpg', 'd1000000-0043-4000-8000-000000000001')$q$) is not null,
    'no upload into someone else''s screenshot folder');
  perform public._ok(public._err($q$insert into storage.objects (bucket_id, name, owner) values
    ('beta-feedback', 'd1000000-0043-4000-8000-000000000001/x.jpg', 'd1000000-0043-4000-8000-000000000001')$q$) is null,
    'upload into one''s own folder works');
  reset role;

  perform set_config('role', 'anon', true);
  perform public._ok(public._err($q$insert into public.beta_diagnostics (id, kind, area, detail, app_version, build, os_version, device_model, occurred_at)
    values ('e0000000-0043-4000-8000-000000000009', 'error', 'x', 'y', '0', '0', 'iOS', 'm', now())$q$) is not null,
    'signed-out clients cannot send anything');
  reset role;

  -- Daily cap.
  insert into public.beta_feedback (id, user_id, kind, message, app_version, build, os_version, device_model)
    select gen_random_uuid(), ben, 'idea', 'n' || g, '0', '0', 'iOS', 'm' from generate_series(1, 30) g;
  perform public._ok(public._err($q$insert into public.beta_feedback (id, user_id, kind, message, app_version, build, os_version, device_model)
    values (gen_random_uuid(), 'd2000000-0043-4000-8000-000000000002', 'idea', 'one more', '0', '0', 'iOS', 'm')$q$) is not null,
    'the 31st feedback in a day is refused');

  perform public._ok((select count(*) from public.beta_feedback where user_id = ana) = 1, 'the owner (dashboard) sees what was sent');
end $$;

rollback;
