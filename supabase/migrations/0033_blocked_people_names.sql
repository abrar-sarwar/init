-- 0033: the people you blocked, with their names (stabilization Phase 6, ADR 0036).
--
-- Once you block someone, `public_profiles` hides them from you (0004), so the app could no longer
-- say who is on your own block list and showed "Someone you blocked" for everyone. This function
-- returns, for the caller's own blocks only, the blocked person's handle and display name and when
-- the block was made. Nothing else: no avatar, bio, goals or any other column.
--
-- It never reveals who blocked the caller: it reads only rows whose blocker is the caller. An
-- unauthenticated caller (no auth.uid()) gets no rows. Additive; no table or policy changes.
-- Numbered 0033 because 0031 and 0032 are taken on other branches (AI foundation, notifications).
--
-- NOT applied to any database, local or hosted. Applying it is a deploy and needs approval.

create function public.my_blocked_people()
returns table (blocked_id uuid, handle text, display_name text, blocked_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select b.blocked_id, p.handle, p.display_name, b.created_at
  from public.user_blocks b
  left join public.profiles p on p.id = b.blocked_id
  where (select auth.uid()) is not null
    and b.blocker_id = (select auth.uid())
  order by b.created_at desc;
$$;

comment on function public.my_blocked_people() is
  'The caller''s own blocks with the blocked person''s handle and display name only. Never lists who blocked the caller.';

revoke execute on function public.my_blocked_people() from public, anon;
grant execute on function public.my_blocked_people() to authenticated;
