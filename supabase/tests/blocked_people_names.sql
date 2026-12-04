-- Run with psql -X -v ON_ERROR_STOP=1 against a disposable local database
-- after applying all migrations (through 0033). A failed assertion raises an error.
begin;

insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0001-4000-8000-0000000000a1', '{"display_name": "Ana"}'),
  ('b0000000-0002-4000-8000-0000000000b2', '{"display_name": "Bao"}'),
  ('c0000000-0003-4000-8000-0000000000c3', '{"display_name": "Cy"}');

update public.profiles set handle = 'ana_blocks', bio = 'secret bio', avatar_url = 'a0000000-0001-4000-8000-0000000000a1/avatar-abcdef1234.jpg'
  where id = 'a0000000-0001-4000-8000-0000000000a1';
update public.profiles set handle = 'bao_blocked', bio = 'secret bio', avatar_url = 'b0000000-0002-4000-8000-0000000000b2/avatar-abcdef1234.jpg'
  where id = 'b0000000-0002-4000-8000-0000000000b2';
update public.profiles set handle = 'cy_blocker' where id = 'c0000000-0003-4000-8000-0000000000c3';

-- Ana blocks Bao. Cy blocks Ana (Ana must never learn this).
insert into public.user_blocks (blocker_id, blocked_id) values
  ('a0000000-0001-4000-8000-0000000000a1', 'b0000000-0002-4000-8000-0000000000b2'),
  ('c0000000-0003-4000-8000-0000000000c3', 'a0000000-0001-4000-8000-0000000000a1');

-- The function returns exactly four columns: no avatar, bio or anything else.
do $$
begin
  if (select array_agg(p.parameter_name::text order by p.ordinal_position)
      from information_schema.parameters p
      join information_schema.routines r on r.specific_name = p.specific_name
      where r.routine_schema = 'public' and r.routine_name = 'my_blocked_people' and p.parameter_mode = 'OUT')
     is distinct from array['blocked_id', 'handle', 'display_name', 'blocked_at'] then
    raise exception 'my_blocked_people exposes an unexpected shape';
  end if;
  if has_function_privilege('anon', 'public.my_blocked_people()', 'execute') then
    raise exception 'anon can call my_blocked_people';
  end if;
  if not has_function_privilege('authenticated', 'public.my_blocked_people()', 'execute') then
    raise exception 'authenticated cannot call my_blocked_people';
  end if;
end;
$$;

set local role authenticated;

-- Ana sees Bao, by name, and nobody else; in particular not Cy, who blocked her.
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
do $$
begin
  if (select count(*) from public.my_blocked_people()) <> 1
    or not exists (
      select from public.my_blocked_people()
      where blocked_id = 'b0000000-0002-4000-8000-0000000000b2'
        and handle = 'bao_blocked' and display_name = 'Bao' and blocked_at is not null
    ) then
    raise exception 'Ana does not see exactly her own block, with the name';
  end if;
  if exists (select from public.my_blocked_people() where blocked_id = 'c0000000-0003-4000-8000-0000000000c3') then
    raise exception 'The function reveals who blocked the caller';
  end if;
end;
$$;

-- Bao blocked nobody: he sees nothing, and never that Ana blocked him.
select set_config('request.jwt.claim.sub', 'b0000000-0002-4000-8000-0000000000b2', true);
do $$
begin
  if exists (select from public.my_blocked_people()) then
    raise exception 'A blocked person learns of the block';
  end if;
end;
$$;

-- Cy sees Ana.
select set_config('request.jwt.claim.sub', 'c0000000-0003-4000-8000-0000000000c3', true);
do $$
begin
  if (select array_agg(handle) from public.my_blocked_people()) is distinct from array['ana_blocks'] then
    raise exception 'Cy does not see Ana';
  end if;
end;
$$;

-- The name is the snapshot from block time: a later rename is not seen.
reset role;
update public.profiles set handle = 'bao_renamed', display_name = 'Bao Renamed'
  where id = 'b0000000-0002-4000-8000-0000000000b2';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
do $$
begin
  if not exists (
    select from public.my_blocked_people()
    where blocked_id = 'b0000000-0002-4000-8000-0000000000b2' and handle = 'bao_blocked' and display_name = 'Bao'
  ) then
    raise exception 'A rename after the block is visible to the blocker';
  end if;
end;
$$;

-- Cy blocked Ana first. If Ana blocks Cy back she learns no name (public_profiles already hid Cy from her),
-- and she cannot follow Cy's renames.
insert into public.user_blocks (blocker_id, blocked_id, blocked_handle, blocked_display_name)
values ('a0000000-0001-4000-8000-0000000000a1', 'c0000000-0003-4000-8000-0000000000c3', 'forged', 'Forged');
reset role;
update public.profiles set handle = 'cy_renamed', display_name = 'Cy Renamed'
  where id = 'c0000000-0003-4000-8000-0000000000c3';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
do $$
begin
  if exists (
    select from public.my_blocked_people()
    where blocked_id = 'c0000000-0003-4000-8000-0000000000c3' and (handle is not null or display_name is not null)
  ) then
    raise exception 'Blocking back reveals the name of someone who blocked the caller (or a forged snapshot was kept)';
  end if;
  if not exists (select from public.my_blocked_people() where blocked_id = 'c0000000-0003-4000-8000-0000000000c3') then
    raise exception 'Ana''s own block on Cy is missing';
  end if;
end;
$$;
delete from public.user_blocks
  where blocker_id = 'a0000000-0001-4000-8000-0000000000a1' and blocked_id = 'c0000000-0003-4000-8000-0000000000c3';

-- Unblocking removes the row.
select set_config('request.jwt.claim.sub', 'a0000000-0001-4000-8000-0000000000a1', true);
delete from public.user_blocks where blocker_id = auth.uid() and blocked_id = 'b0000000-0002-4000-8000-0000000000b2';
do $$
begin
  if exists (select from public.my_blocked_people()) then
    raise exception 'An unblocked person is still listed';
  end if;
end;
$$;

-- No signed-in user: no rows.
select set_config('request.jwt.claim.sub', '', true);
do $$
begin
  if exists (select from public.my_blocked_people()) then
    raise exception 'An unauthenticated caller gets rows';
  end if;
end;
$$;

reset role;
rollback;
