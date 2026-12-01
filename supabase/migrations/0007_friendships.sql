-- Mutual relationships. Writes use the authenticated caller and purpose-specific transitions.
create table public.friendships (
  requester_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  requested_at timestamptz not null default now(),
  accepted_at timestamptz,
  check (requester_id <> recipient_id),
  primary key (requester_id, recipient_id)
);

create unique index friendships_pair_idx on public.friendships (
  least(requester_id, recipient_id), greatest(requester_id, recipient_id)
);
create index friendships_recipient_idx on public.friendships (recipient_id);
alter table public.friendships enable row level security;
revoke all on table public.friendships from public, anon, authenticated;
grant select on table public.friendships to authenticated;
create policy "friendships: participants can read visible relationships"
  on public.friendships for select to authenticated
  using (
    (select auth.uid()) in (requester_id, recipient_id)
    and not init_authorization.is_blocked_with(
      case when requester_id = (select auth.uid()) then recipient_id else requester_id end
    )
  );

create function public.search_friend_handles(prefix text)
returns table (id uuid, handle text, "displayName" text, bio text, "avatarURL" text)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.handle, p.display_name, p.bio, p.avatar_url
  from public.public_profiles p
  where (select auth.uid()) is not null
    and p.id <> (select auth.uid())
    and prefix ~ '^[a-z0-9_.]{3,20}$'
    and left(lower(p.handle), length(prefix)) = prefix
  order by lower(p.handle)
  limit 20;
$$;

create function public.list_friend_connections()
returns table (person jsonb, status text)
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('id', p.id, 'handle', p.handle, 'displayName', p.display_name, 'bio', p.bio, 'avatarURL', p.avatar_url),
    case when f.accepted_at is not null then 'friends'
         when f.requester_id = (select auth.uid()) then 'outgoing' else 'incoming' end
  from public.friendships f
  join public.public_profiles p on p.id = case when f.requester_id = (select auth.uid()) then f.recipient_id else f.requester_id end
  where (select auth.uid()) in (f.requester_id, f.recipient_id)
  order by lower(p.handle);
$$;

create function public.change_friendship(other uuid, action text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  affected integer;
begin
  if me is null or other is null or me = other or init_authorization.is_blocked_with(other) then
    return false;
  end if;
  case action
    when 'request' then
      if not exists (select 1 from public.public_profiles p where p.id = other) then
        return false;
      end if;
      insert into public.friendships (requester_id, recipient_id) values (me, other)
      on conflict do nothing;
    when 'accept' then
      update public.friendships set accepted_at = now()
      where requester_id = other and recipient_id = me and accepted_at is null;
    when 'decline' then
      delete from public.friendships where requester_id = other and recipient_id = me and accepted_at is null;
    when 'remove' then
      delete from public.friendships
      where (requester_id = me and recipient_id = other)
         or (requester_id = other and recipient_id = me and accepted_at is not null);
    else
      return false;
  end case;
  get diagnostics affected = row_count;
  return affected = 1;
end;
$$;

revoke execute on function public.search_friend_handles(text) from public, anon, authenticated;
revoke execute on function public.list_friend_connections() from public, anon, authenticated;
revoke execute on function public.change_friendship(uuid, text) from public, anon, authenticated;
grant execute on function public.search_friend_handles(text) to authenticated;
grant execute on function public.list_friend_connections() to authenticated;
grant execute on function public.change_friendship(uuid, text) to authenticated;
