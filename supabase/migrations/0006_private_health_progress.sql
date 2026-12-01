-- Sharing a goal does not authorize sharing progress read from Apple Health.
alter policy "progress_entries: readable when the goal is readable"
  on public.progress_entries
  using (
    owner_id = (select auth.uid())
    or (source <> 'health_kit' and public.can_view_goal(goal_id))
  );
