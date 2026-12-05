-- Friends beta security fixes (docs/security/FRIENDS_BETA_SECURITY_REVIEW.md). Two policy changes, nothing else.
-- **Not applied to any hosted database.** No data is deleted, no column is dropped, no function is changed.
--
-- 1. circle_members INSERT: a circle owner can no longer write a membership row for SOMEONE ELSE.
--    Before: 0001's policy "circle_members: owner admits, or self-join with approved request" let the owner insert any
--    user_id as 'member' or 'admin' (only 'owner' was excluded), and 0001/0029's consume trigger exempts the owner as
--    writer. 0029's admission trigger checks only the seat limit and blocks, never consent. A forced member becomes a
--    circle-mate of everyone in the circle, which unlocks goal_signals (0030), circle-visible achievements (0017/0020),
--    cosmetics (0024), circle_members_public / circle pod (0029) and challenge invitations, without their consent.
--    After: the only row an API caller may insert is their OWN row, as 'member', while holding an approved join request
--    (the legacy 0001 self-join, which the consume trigger then deletes). Every other legitimate admission already runs
--    in a SECURITY DEFINER function owned by the table owner, which row level security does not apply to:
--      * the owner row on circle creation          public.handle_new_circle() trigger (also via adopt_local_circle)
--      * redeeming an invite code                  public.redeem_circle_invite -> init_authorization.admit_circle_member
--      * joining a public circle                   public.join_public_circle  -> init_authorization.admit_circle_member
--      * approving a join request                  public.resolve_circle_request -> init_authorization.admit_circle_member
--    Role changes for people who are already members (owner promotes a member to admin) are UPDATEs and are unchanged.
--    The iOS client (InItSupabase) never inserts into circle_members; it uses the RPCs above.
--
-- 2. progress_entries SELECT: people who can view someone else's goal (public goal, or 'circles' goal shared with a
--    circle they are in) no longer see entries that came from the device's sensors or places. 0006 hid only
--    source = 'health_kit'. Now also hidden from non-owners: source 'location' and 'motion', and any entry with
--    evidence 'attendance_detected' (it says "the device saw this person at a saved place" and when). Values are the
--    snake_case encodings of InItCore.ProgressSource / EvidenceClassification (0001 + 0002 CHECK constraints).
--    The owner still reads every own entry. The iOS client does not read progress_entries from Supabase at all.
--
-- Existing rows are not touched. To review memberships that may have been written by an owner for someone else
-- (heuristic: there is no record of HOW a row was created; members of private circles have no self-service path, and
-- every admin row is worth a look), run as an operator:
--   select m.circle_id, c.name, c.visibility, m.user_id, m.role, m.created_at
--   from public.circle_members m join public.circles c on c.id = m.circle_id
--   where m.role <> 'owner' and (m.role = 'admin' or c.visibility = 'private')
--   order by m.created_at;
--
-- Rollback (restores the 0001 insert rule and the 0006 read rule exactly; the policy keeps its 0042 name):
--   alter policy "circle_members: self-join with approved request" on public.circle_members
--     with check (role <> 'owner' and (public.is_circle_owner(circle_id) or (user_id = (select auth.uid())
--       and role = 'member' and exists (select 1 from public.circle_join_requests r
--         where r.circle_id = circle_members.circle_id and r.user_id = (select auth.uid()) and r.status = 'approved'))));
--   alter policy "progress_entries: readable when the goal is readable" on public.progress_entries
--     using (owner_id = (select auth.uid()) or (source <> 'health_kit' and public.can_view_goal(goal_id)));
--
-- The policy is ALTERed in place (as 0004/0006/0029 do), not dropped and re-created, so circle_members keeps exactly
-- one INSERT policy. It is renamed because its old name ("owner admits, ...") would now be false.

-- 1. circle_members: self-join only ----------------------------------------------------------------------------------

do $$
begin
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'circle_members'
             -- Postgres truncates identifiers to 63 bytes, so 0001's name is stored without its last letters.
             and policyname = left('circle_members: owner admits, or self-join with approved request', 63)) then
    alter policy "circle_members: owner admits, or self-join with approved request" on public.circle_members
      rename to "circle_members: self-join with approved request";
  end if;
end $$;

alter policy "circle_members: self-join with approved request"
  on public.circle_members
  with check (
    user_id = (select auth.uid())
    and role = 'member'
    and exists (
      select 1 from public.circle_join_requests r
      where r.circle_id = circle_members.circle_id
        and r.user_id = (select auth.uid())
        and r.status = 'approved'
    )
  );

comment on table public.circle_members is
  'Membership rows. The owner row is created automatically when a circle is inserted. Other rows are written by the '
  'admission functions (redeem_circle_invite, join_public_circle, resolve_circle_request) or by the user themselves, '
  'as member, while holding an approved join request (0042). Nobody inserts a row for another user through the API.';

-- 2. progress_entries: sensor and place entries stay with their owner ------------------------------------------------

alter policy "progress_entries: readable when the goal is readable"
  on public.progress_entries
  using (
    owner_id = (select auth.uid())
    or (
      source not in ('health_kit', 'location', 'motion')
      and evidence <> 'attendance_detected'
      and public.can_view_goal(goal_id)
    )
  );
