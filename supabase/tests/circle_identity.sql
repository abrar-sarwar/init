-- Circle identity: authorization of picture edits, role/ownership protection, storage policies.
-- Run via scripts/db-test.sh against a disposable local database after all migrations.
-- Each check runs as the `authenticated` role with the given user's JWT subject.

begin;

-- Created inside the transaction so the rollback removes it: outside it, the helper (executable by PUBLIC) stayed behind
-- in the public schema of whatever database the test ran on.
create or replace function public._t(label text, uid uuid, stmt text, expect text)
returns void language plpgsql as $$
declare n int := 0; failed boolean := false;
begin
  perform set_config('request.jwt.claim.sub', coalesce(uid::text, ''), true);
  set local role authenticated;
  begin
    execute stmt;
    get diagnostics n = row_count;
  exception when others then
    failed := true;
  end;
  reset role;
  if expect = 'ok' and (failed or n < 1) then raise exception 'FAIL [%] expected success, got % rows, error=%', label, n, failed; end if;
  if expect = 'denied' and (not failed and n > 0) then raise exception 'FAIL [%] expected denial but % rows changed', label, n; end if;
  raise notice 'pass: %', label;
end $$;

insert into auth.users (id) values
  ('a1000000-0000-4000-8000-000000000001'), -- owner
  ('a2000000-0000-4000-8000-000000000002'), -- admin
  ('a3000000-0000-4000-8000-000000000003'), -- member
  ('a4000000-0000-4000-8000-000000000004'); -- outsider

-- A legacy-shaped circle (no identity columns named) keeps working and defaults to the pea pod.
insert into public.circles (id, owner_id, name, visibility) values
  ('c1000000-0000-4000-8000-000000000001', 'a1000000-0000-4000-8000-000000000001', 'Private crew', 'private'),
  ('c2000000-0000-4000-8000-000000000002', 'a1000000-0000-4000-8000-000000000001', 'Open crew', 'public');

do $$ begin
  if (select identity_kind from public.circles where id = 'c1000000-0000-4000-8000-000000000001') <> 'default' then
    raise exception 'FAIL existing circles must default to the pea-pod emblem';
  end if;
  raise notice 'pass: existing circles default to the pea-pod emblem';
end $$;

-- Since 0042 an owner can't insert other people's rows through the API (they join through an invite, the public
-- join or an approved request). The fixture members are seeded directly, as the database owner.
select public._t('owner cannot add members directly', 'a1000000-0000-4000-8000-000000000001',
  $q$insert into public.circle_members (circle_id, user_id, role) values
     ('c1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002','member')$q$, 'denied');
insert into public.circle_members (circle_id, user_id, role) values
  ('c1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002','member'),
  ('c1000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000003','member'),
  ('c2000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000002','member'),
  ('c2000000-0000-4000-8000-000000000002','a3000000-0000-4000-8000-000000000003','member');
select public._t('owner promotes admin', 'a1000000-0000-4000-8000-000000000001',
  $q$update public.circle_members set role='admin' where user_id='a2000000-0000-4000-8000-000000000002'$q$, 'ok');

-- Picture edits
select public._t('owner updates picture', 'a1000000-0000-4000-8000-000000000001',
  $q$update public.circles set identity_kind='emblem', emblem_id='bolt', background_color_id='forest', foreground_color_id='pea', pattern_id='dots' where id='c1000000-0000-4000-8000-000000000001'$q$, 'ok');
select public._t('admin updates picture', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circles set identity_kind='initials', initials='IC', background_color_id='sky' where id='c1000000-0000-4000-8000-000000000001'$q$, 'ok');
select public._t('admin updates name and description', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circles set name='Iron crew', tagline='Lift together' where id='c1000000-0000-4000-8000-000000000001'$q$, 'ok');
select public._t('member cannot update picture', 'a3000000-0000-4000-8000-000000000003',
  $q$update public.circles set identity_kind='default' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('nonmember cannot update picture', 'a4000000-0000-4000-8000-000000000004',
  $q$update public.circles set identity_kind='default' where id='c2000000-0000-4000-8000-000000000002'$q$, 'denied');
select public._t('nonmember cannot update private circle', 'a4000000-0000-4000-8000-000000000004',
  $q$update public.circles set name='x' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');

-- Admin limits
select public._t('admin cannot take ownership', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circles set owner_id='a2000000-0000-4000-8000-000000000002' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('admin cannot change visibility', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circles set visibility='public' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('admin cannot change categories', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circles set focus_categories='{fitness}' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('admin cannot change message of the day', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circles set message_of_the_day='hi' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('admin cannot delete the circle', 'a2000000-0000-4000-8000-000000000002',
  $q$delete from public.circles where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('admin cannot make themselves owner', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circle_members set role='owner' where user_id='a2000000-0000-4000-8000-000000000002'$q$, 'denied');
select public._t('member cannot promote themselves', 'a3000000-0000-4000-8000-000000000003',
  $q$update public.circle_members set role='admin' where user_id='a3000000-0000-4000-8000-000000000003'$q$, 'denied');
select public._t('admin cannot promote a member', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circle_members set role='admin' where user_id='a3000000-0000-4000-8000-000000000003'$q$, 'denied');
select public._t('admin cannot add members', 'a2000000-0000-4000-8000-000000000002',
  $q$insert into public.circle_members (circle_id, user_id, role) values ('c1000000-0000-4000-8000-000000000001','a4000000-0000-4000-8000-000000000004','member')$q$, 'denied');
select public._t('member cannot delete the circle', 'a3000000-0000-4000-8000-000000000003',
  $q$delete from public.circles where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');

-- Cross-account: another member reads the admin's change on the very same row.
do $$ declare k text; n text; begin
  perform set_config('request.jwt.claim.sub', 'a3000000-0000-4000-8000-000000000003', true);
  set local role authenticated;
  select identity_kind, name into k, n from public.circles where id = 'c1000000-0000-4000-8000-000000000001';
  reset role;
  if k <> 'initials' or n <> 'Iron crew' then raise exception 'FAIL member does not see the admin''s change (% / %)', k, n; end if;
  raise notice 'pass: a second account reads the first account''s picture change on the same circle';
end $$;

-- Column constraints
select public._t('image identity needs a stored path', 'a1000000-0000-4000-8000-000000000001',
  $q$update public.circles set identity_kind='image' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('picture path must be in the circle''s own folder', 'a1000000-0000-4000-8000-000000000001',
  $q$update public.circles set identity_kind='image', avatar_path='c2000000-0000-4000-8000-000000000002/aaaaaaaa-0000-4000-8000-000000000001.jpg' where id='c1000000-0000-4000-8000-000000000001'$q$, 'denied');
select public._t('own-folder picture path is accepted', 'a2000000-0000-4000-8000-000000000002',
  $q$update public.circles set identity_kind='image', avatar_path='c1000000-0000-4000-8000-000000000001/aaaaaaaa-0000-4000-8000-000000000001.jpg' where id='c1000000-0000-4000-8000-000000000001'$q$, 'ok');

-- Storage: uploads
select public._t('owner uploads a picture', 'a1000000-0000-4000-8000-000000000001',
  $q$insert into storage.objects (bucket_id, name, owner_id) values ('circle-avatars','c1000000-0000-4000-8000-000000000001/aaaaaaaa-0000-4000-8000-000000000001.jpg','a1000000-0000-4000-8000-000000000001')$q$, 'ok');
select public._t('admin uploads a picture', 'a2000000-0000-4000-8000-000000000002',
  $q$insert into storage.objects (bucket_id, name, owner_id) values ('circle-avatars','c1000000-0000-4000-8000-000000000001/aaaaaaaa-0000-4000-8000-000000000002.jpg','a2000000-0000-4000-8000-000000000002')$q$, 'ok');
select public._t('member cannot upload', 'a3000000-0000-4000-8000-000000000003',
  $q$insert into storage.objects (bucket_id, name, owner_id) values ('circle-avatars','c1000000-0000-4000-8000-000000000001/aaaaaaaa-0000-4000-8000-000000000003.jpg','a3000000-0000-4000-8000-000000000003')$q$, 'denied');
select public._t('nonmember cannot upload', 'a4000000-0000-4000-8000-000000000004',
  $q$insert into storage.objects (bucket_id, name, owner_id) values ('circle-avatars','c2000000-0000-4000-8000-000000000002/aaaaaaaa-0000-4000-8000-000000000004.jpg','a4000000-0000-4000-8000-000000000004')$q$, 'denied');
select public._t('admin cannot upload into another circle''s folder', 'a2000000-0000-4000-8000-000000000002',
  $q$insert into storage.objects (bucket_id, name, owner_id) values ('circle-avatars','d9000000-0000-4000-8000-000000000009/aaaaaaaa-0000-4000-8000-000000000005.jpg','a2000000-0000-4000-8000-000000000002')$q$, 'denied');
select public._t('malformed folder names are refused', 'a1000000-0000-4000-8000-000000000001',
  $q$insert into storage.objects (bucket_id, name, owner_id) values ('circle-avatars','not-a-uuid/x.jpg','a1000000-0000-4000-8000-000000000001')$q$, 'denied');

-- Storage: replace and remove
select public._t('member cannot replace a picture', 'a3000000-0000-4000-8000-000000000003',
  $q$update storage.objects set metadata='{"x":1}' where bucket_id='circle-avatars' and name like 'c1000000-%'$q$, 'denied');
select public._t('nonmember cannot replace a picture', 'a4000000-0000-4000-8000-000000000004',
  $q$update storage.objects set metadata='{"x":1}' where bucket_id='circle-avatars' and name like 'c1000000-%'$q$, 'denied');
select public._t('admin replaces a picture', 'a2000000-0000-4000-8000-000000000002',
  $q$update storage.objects set metadata='{"x":1}' where bucket_id='circle-avatars' and name like 'c1000000-%0001.jpg'$q$, 'ok');
select public._t('member cannot remove a picture', 'a3000000-0000-4000-8000-000000000003',
  $q$delete from storage.objects where bucket_id='circle-avatars' and name like 'c1000000-%'$q$, 'denied');

-- Storage: reads follow circle visibility
reset role;
insert into storage.objects (bucket_id, name, owner_id) values
  ('circle-avatars','c2000000-0000-4000-8000-000000000002/aaaaaaaa-0000-4000-8000-000000000006.jpg','a1000000-0000-4000-8000-000000000001');
select public._t('member reads a private circle picture', 'a3000000-0000-4000-8000-000000000003',
  $q$select 1 from storage.objects where bucket_id='circle-avatars' and name like 'c1000000-%'$q$, 'ok');
do $$ declare n int; begin
  perform set_config('request.jwt.claim.sub', 'a4000000-0000-4000-8000-000000000004', true);
  set local role authenticated;
  select count(*) into n from storage.objects where bucket_id='circle-avatars' and name like 'c1000000-%';
  reset role;
  if n <> 0 then raise exception 'FAIL nonmember can read a private circle picture'; end if;
  raise notice 'pass: nonmember cannot read a private circle picture';
end $$;
select public._t('nonmember reads a public circle picture', 'a4000000-0000-4000-8000-000000000004',
  $q$select 1 from storage.objects where bucket_id='circle-avatars' and name like 'c2000000-%'$q$, 'ok');
do $$ declare n int; begin
  set local role anon;
  select count(*) into n from storage.objects where bucket_id='circle-avatars';
  reset role;
  if n <> 0 then raise exception 'FAIL anonymous users can read circle pictures'; end if;
  raise notice 'pass: anonymous users cannot read circle pictures';
end $$;

-- Bucket configuration
do $$ declare b record; begin
  select * into b from storage.buckets where id = 'circle-avatars';
  if b.public or b.file_size_limit <> 2097152 or b.allowed_mime_types <> array['image/jpeg','image/png'] then
    raise exception 'FAIL bucket must be private, 2 MB, jpeg/png only';
  end if;
  raise notice 'pass: bucket is private, 2 MB, jpeg/png only';
end $$;

drop function public._t(text, uuid, text, text);
rollback;
