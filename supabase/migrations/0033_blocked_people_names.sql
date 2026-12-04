-- 0033: the people you blocked, with their names (stabilization Phase 6, ADR 0036).
--
-- Once you block someone, `public_profiles` hides them from you (0004), so the app could no longer
-- say who is on your own block list and showed "Someone you blocked" for everyone. This function
-- returns, for the caller's own blocks only, the blocked person's handle and display name (as
-- snapshotted below) and when the block was made. Nothing else: no avatar, bio, goals or any other column.
--
-- It never reveals who blocked the caller: it reads only rows whose blocker is the caller. An
-- unauthenticated caller (no auth.uid()) gets no rows. Adds two snapshot columns to `user_blocks`;
-- no policy changes.
-- Numbered 0033 because 0031 and 0032 are taken on other branches (AI foundation, notifications).
--
-- The name is a snapshot taken when the block is made, from what `public_profiles` showed the
-- blocker at that moment: if the other person had already blocked them, `public_profiles` hid that
-- person, so the snapshot is empty. Returning the blocked person's current name instead would let
-- someone who was blocked block back and keep watching the blocker's renames.
--
-- NOT applied to any database, local or hosted. Applying it is a deploy and needs approval.

-- 1. The snapshot on the block itself --------------------------------------------------------------------
alter table public.user_blocks
  add column blocked_handle text,
  add column blocked_display_name text;

comment on column public.user_blocks.blocked_handle is
  'The blocked person''s handle as the blocker could see it when the block was made (null if it was hidden from them).';

-- Fills the snapshot whatever the client sent. `security definer` because the blocker cannot read the
-- owner-only `profiles` row; it reads only the two public columns, and only when `public_profiles`
-- would have shown them (no block from the other side yet; the new row is not inserted yet).
create function init_authorization.snapshot_blocked_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.blocked_handle := null;
  new.blocked_display_name := null;
  select p.handle, p.display_name into new.blocked_handle, new.blocked_display_name
  from public.profiles p
  where p.id = new.blocked_id
    and not exists (
      select 1 from public.user_blocks r
      where r.blocker_id = new.blocked_id and r.blocked_id = new.blocker_id
    );
  return new;
end;
$$;

revoke execute on function init_authorization.snapshot_blocked_name() from public, anon, authenticated;

create trigger user_blocks_snapshot_name
  before insert on public.user_blocks
  for each row execute function init_authorization.snapshot_blocked_name();

-- Blocks made before this migration: the snapshot is what public_profiles would show now.
update public.user_blocks b set
  blocked_handle = p.handle,
  blocked_display_name = p.display_name
from public.profiles p
where p.id = b.blocked_id
  and not exists (
    select 1 from public.user_blocks r where r.blocker_id = b.blocked_id and r.blocked_id = b.blocker_id
  );

-- 2. The caller's own blocks ------------------------------------------------------------------------------
create function public.my_blocked_people()
returns table (blocked_id uuid, handle text, display_name text, blocked_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select b.blocked_id, b.blocked_handle, b.blocked_display_name, b.created_at
  from public.user_blocks b
  where (select auth.uid()) is not null
    and b.blocker_id = (select auth.uid())
  order by b.created_at desc;
$$;

comment on function public.my_blocked_people() is
  'The caller''s own blocks with the handle and display name snapshotted when each block was made. Never lists who blocked the caller.';

revoke execute on function public.my_blocked_people() from public, anon;
grant execute on function public.my_blocked_people() to authenticated;
