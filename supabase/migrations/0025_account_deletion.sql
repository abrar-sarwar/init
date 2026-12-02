-- 0025_account_deletion.sql
-- Server-side account deletion (App Store guideline 5.1.1(v)). Not applied to any hosted database by this change.
--
-- Shape:
--   public.delete_my_account()                 the only client entry point. Bound to auth.uid(); deletes the caller.
--   init_account_deletion.prepare(user_id)     runs BEFORE DELETE on auth.users, so every deletion path (this function,
--                                              the dashboard, the Auth admin API) hands over what other people still
--                                              need before the foreign keys cascade.
--   everything else                            the existing ON DELETE CASCADE rules (verified by
--                                              supabase/tests/account_deletion.sql: no row anywhere may reference the
--                                              user afterwards).
-- The data map (table -> deleted / anonymised / kept, and why) is in docs/SECURITY.md.
--
-- Rules for what OTHER people keep:
--   * Circle the user owns: ownership passes to the oldest admin, else the longest-standing member. A circle with
--     nobody else in it is deleted. Circle images of transferred circles stay.
--   * Shared commitment (group_challenges) the user created: while anyone else is still in it, it continues. The
--     creator role passes to the circle's owner or admin who is in it, else the longest-standing joined member.
--     With nobody else in it, it is deleted. (Closes the L8 deferral: creator_id used to cascade and erase
--     everyone's shared history.)
--   * Circle-wide feed events keep no personal identifiers (actor and publisher are set to null).
--   * Everything the user wrote to a person (messages, encouragements) or made for a person (focus rooms they
--     host) is deleted, including the other person's copy.

create schema if not exists init_account_deletion;
revoke all on schema init_account_deletion from public, anon, authenticated;

-- Circle image folders whose circle was deleted along with the account. SQL cannot remove Storage objects
-- (Supabase blocks direct deletes on storage.objects, and the file would stay in the bucket), so the prefix is
-- queued for a service-side cleanup that uses the Storage API. The queue holds a circle id, never a person.
create table if not exists init_account_deletion.storage_cleanup_queue (
  id bigint generated always as identity primary key,
  bucket_id text not null,
  path_prefix text not null,
  queued_at timestamptz not null default now(),
  constraint storage_cleanup_queue_prefix_unique unique (bucket_id, path_prefix)
);
alter table init_account_deletion.storage_cleanup_queue enable row level security;
revoke all on init_account_deletion.storage_cleanup_queue from public, anon, authenticated;

-- Wrong rules: deleting an owner or a creator must never cascade into other people's circle or commitment. The
-- prepare step hands both over first, so these are only a safety net that fails loudly instead of erasing history.
alter table public.circles drop constraint circles_owner_id_fkey;
alter table public.circles
  add constraint circles_owner_id_fkey foreign key (owner_id) references auth.users (id) on delete restrict;

alter table public.group_challenges drop constraint group_challenges_creator_id_fkey;
alter table public.group_challenges
  add constraint group_challenges_creator_id_fkey foreign key (creator_id) references public.profiles (id) on delete restrict;

-- Wrong behaviour found while testing: the guard below restored decided_by on every update that did not change the
-- status, so the ON DELETE SET NULL on circle_join_requests.decided_by could never take effect and deleting anyone
-- who had decided a join request failed. The one extra rule: decided_by may be cleared once the person it names no
-- longer exists. Everything else is the 0001 guard unchanged.
create or replace function public.guard_circle_join_request_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.circle_id <> old.circle_id or new.user_id <> old.user_id then
    raise exception 'circle_join_requests.circle_id and circle_join_requests.user_id are immutable'
      using errcode = 'check_violation';
  end if;
  -- The only legal change is a single decision: pending -> approved | declined. Completed decisions
  -- are final, and deciders can never rewrite what the requester wrote.
  if new.message is distinct from old.message then
    raise exception 'circle_join_requests.message is immutable' using errcode = 'check_violation';
  end if;
  if new.status = old.status then
    if new.decided_by is null and old.decided_by is not null
       and not exists (select 1 from auth.users u where u.id = old.decided_by) then
      -- The decider's account was deleted: anonymise, keep the decision and its time.
      new.decided_at := old.decided_at;
      return new;
    end if;
    new.decided_by := old.decided_by;
    new.decided_at := old.decided_at;
    return new;
  end if;
  if old.status <> 'pending' or new.status not in ('approved', 'declined') then
    raise exception 'a join request can only move from pending to approved or declined'
      using errcode = 'check_violation';
  end if;
  new.decided_by := (select auth.uid());
  new.decided_at := now();
  return new;
end;
$$;

create or replace function init_account_deletion.prepare(doomed uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  circle_row record;
  heir uuid;
  challenge_row record;
begin
  -- 1. Circles the user owns.
  for circle_row in select c.id, c.avatar_path from public.circles c where c.owner_id = doomed for update loop
    select m.user_id into heir
    from public.circle_members m
    where m.circle_id = circle_row.id and m.user_id <> doomed
    order by (m.role = 'admin') desc, m.created_at, m.user_id
    limit 1;

    if heir is null then
      insert into init_account_deletion.storage_cleanup_queue (bucket_id, path_prefix)
      values ('circle-avatars', circle_row.id::text || '/')
      on conflict do nothing;
      delete from public.circles where id = circle_row.id;
    else
      update public.circles set owner_id = heir where id = circle_row.id;
      update public.circle_members set role = 'owner' where circle_id = circle_row.id and user_id = heir;
    end if;
  end loop;

  -- 2. Shared commitments the user created (circle commitments of deleted circles are already gone).
  for challenge_row in select g.id, g.circle_id from public.group_challenges g where g.creator_id = doomed for update loop
    select cm.user_id into heir
    from public.challenge_members cm
    left join public.circle_members m on m.circle_id = challenge_row.circle_id and m.user_id = cm.user_id
    where cm.challenge_id = challenge_row.id and cm.user_id <> doomed and cm.left_at is null
    order by (case m.role when 'owner' then 0 when 'admin' then 1 else 2 end), cm.joined_at, cm.user_id
    limit 1;

    if heir is null then
      delete from public.group_challenges where id = challenge_row.id;
    else
      update public.group_challenges set creator_id = heir where id = challenge_row.id;
      -- Invitations the creator sent stay valid for the people still invited; they now come from the new creator.
      update public.challenge_invitations set invited_by = heir
      where challenge_id = challenge_row.id and invited_by = doomed;
    end if;
  end loop;

  -- Invitations this user sent for commitments they did not create.
  update public.challenge_invitations i set invited_by = g.creator_id
  from public.group_challenges g
  where i.challenge_id = g.id and i.invited_by = doomed and g.creator_id <> doomed;

  -- 3. Sign-in state. GoTrue also cascades these from auth.users; stating it keeps the guarantee local and testable.
  delete from auth.refresh_tokens where user_id = doomed::text;
  if to_regclass('auth.sessions') is not null then
    execute 'delete from auth.sessions where user_id = $1' using doomed;
  end if;
end;
$$;
revoke execute on function init_account_deletion.prepare(uuid) from public, anon, authenticated;

create or replace function init_account_deletion.before_user_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform init_account_deletion.prepare(old.id);
  return old;
end;
$$;
revoke execute on function init_account_deletion.before_user_delete() from public, anon, authenticated;

drop trigger if exists init_account_deletion_prepare on auth.users;
create trigger init_account_deletion_prepare
  before delete on auth.users
  for each row execute function init_account_deletion.before_user_delete();

-- Client entry point. Returns true when this call deleted the account and false when it was already gone (a
-- retry after a lost response). Refuses when nobody is signed in. There is no parameter: a caller can only ever
-- delete themselves.
create or replace function public.delete_my_account()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  -- Serialise concurrent calls; a second one finds the row gone.
  perform 1 from auth.users u where u.id = me for update;
  if not found then
    return false;
  end if;
  -- Fires init_account_deletion_prepare, then the ON DELETE CASCADE chain (profiles and everything under it,
  -- sessions, refresh tokens, identities).
  delete from auth.users where id = me;
  return true;
end;
$$;
revoke execute on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
