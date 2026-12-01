-- Only accepted friends can see a recent status. Sharing starts turned off.
create table public.friend_presence (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  shares boolean not null default false,
  status text not null default 'offline' check (status in ('online', 'away', 'focusing', 'offline')),
  updated_at timestamptz not null default now()
);

alter table public.friend_presence enable row level security;
revoke all on table public.friend_presence from public, anon, authenticated;
grant select on table public.friend_presence to authenticated;
create policy "friend presence: own preference only"
  on public.friend_presence for select to authenticated
  using (user_id = (select auth.uid()));

create function public.my_friend_presence_sharing()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((select p.shares from public.friend_presence p where p.user_id = (select auth.uid())), false);
$$;

create function public.set_friend_presence_sharing(enabled boolean)
returns boolean
language sql security definer set search_path = ''
as $$
  with changed as (
    insert into public.friend_presence (user_id, shares)
    select (select auth.uid()), enabled where (select auth.uid()) is not null and enabled is not null
    on conflict (user_id) do update set shares = excluded.shares, status = 'offline', updated_at = now()
    returning user_id
  )
  select exists (select 1 from changed);
$$;

create function public.publish_friend_presence(new_status text)
returns boolean
language sql security definer set search_path = ''
as $$
  with changed as (
    update public.friend_presence
    set status = new_status, updated_at = now()
    where user_id = (select auth.uid()) and shares
      and new_status in ('online', 'away', 'focusing', 'offline')
    returning user_id
  )
  select exists (select 1 from changed);
$$;

create function public.list_friend_presence()
returns table ("userID" uuid, status text)
language sql stable security definer set search_path = ''
as $$
  select p.user_id, case
    when p.updated_at > now() - interval '2 minutes' then p.status
    when p.updated_at > now() - interval '5 minutes' and p.status <> 'offline' then 'away'
    else 'offline'
  end
  from public.friendships f
  join public.friend_presence p
    on p.user_id = case when f.requester_id = (select auth.uid()) then f.recipient_id else f.requester_id end
  where p.shares and f.accepted_at is not null
    and (select auth.uid()) in (f.requester_id, f.recipient_id)
    and not init_authorization.is_blocked_with(p.user_id);
$$;

revoke execute on function public.my_friend_presence_sharing() from public, anon, authenticated;
revoke execute on function public.set_friend_presence_sharing(boolean) from public, anon, authenticated;
revoke execute on function public.publish_friend_presence(text) from public, anon, authenticated;
revoke execute on function public.list_friend_presence() from public, anon, authenticated;
grant execute on function public.my_friend_presence_sharing() to authenticated;
grant execute on function public.set_friend_presence_sharing(boolean) to authenticated;
grant execute on function public.publish_friend_presence(text) to authenticated;
grant execute on function public.list_friend_presence() to authenticated;
