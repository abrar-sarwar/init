-- 0010_presence_devices.sql
-- Presence across several devices. Additive; not applied to any hosted database.
--
-- 0008 kept one status per person, so a phone going offline overwrote an iPad that was still
-- focusing. Each signed-in device now reports its own status, stamped with the server's clock, and
-- friends see one status computed from every device that is still fresh:
--
--   focusing > online > away > offline, over devices heard from in the last 2 minutes;
--   a device last heard from 2 to 5 minutes ago counts as away; older than that, not at all.
--
-- Only the four statuses exist. Sharing is still the single per-person switch in friend_presence,
-- off by default; while it is off nothing a device reports is stored or shown.

create table public.friend_presence_devices (
  user_id uuid not null references public.profiles (id) on delete cascade,
  -- A random identifier the app keeps per installation. Not a hardware identifier.
  device_id text not null constraint friend_presence_devices_device_format check (device_id ~ '^[A-Za-z0-9-]{8,64}$'),
  status text not null check (status in ('online', 'away', 'focusing', 'offline')),
  updated_at timestamptz not null default now(),
  constraint friend_presence_devices_pkey primary key (user_id, device_id)
);

alter table public.friend_presence_devices enable row level security;
revoke all on table public.friend_presence_devices from public, anon, authenticated;
grant select on table public.friend_presence_devices to authenticated;
create policy "friend presence devices: own devices only"
  on public.friend_presence_devices for select to authenticated
  using (user_id = (select auth.uid()));

-- At most this many devices per person are kept; the stalest is replaced.
create function public.publish_device_presence(new_status text, device text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null or new_status not in ('online', 'away', 'focusing', 'offline') or device !~ '^[A-Za-z0-9-]{8,64}$' then
    return false;
  end if;
  if not coalesce((select p.shares from public.friend_presence p where p.user_id = me), false) then
    -- Not sharing: nothing is kept.
    delete from public.friend_presence_devices where user_id = me;
    return false;
  end if;
  insert into public.friend_presence_devices (user_id, device_id, status, updated_at)
  values (me, device, new_status, now())
  on conflict (user_id, device_id) do update set status = excluded.status, updated_at = excluded.updated_at;
  delete from public.friend_presence_devices d
  where d.user_id = me and d.device_id in (
    select device_id from public.friend_presence_devices where user_id = me order by updated_at desc offset 8
  );
  return true;
end;
$$;

-- Turning sharing off forgets every device's status at once.
create or replace function public.set_friend_presence_sharing(enabled boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
begin
  if me is null or enabled is null then
    return false;
  end if;
  insert into public.friend_presence (user_id, shares) values (me, enabled)
  on conflict (user_id) do update set shares = excluded.shares, status = 'offline', updated_at = now();
  if not enabled then
    delete from public.friend_presence_devices where user_id = me;
  end if;
  return true;
end;
$$;

-- One status per friend, from every fresh device (and the single 0008 row from older app builds).
create or replace function public.list_friend_presence()
returns table ("userID" uuid, status text)
language sql stable security definer set search_path = ''
as $$
  with friends as (
    select case when f.requester_id = (select auth.uid()) then f.recipient_id else f.requester_id end as friend_id
    from public.friendships f
    where f.accepted_at is not null and (select auth.uid()) in (f.requester_id, f.recipient_id)
  ),
  reports as (
    select d.user_id, d.status, d.updated_at from public.friend_presence_devices d
    union all
    select p.user_id, p.status, p.updated_at from public.friend_presence p
  ),
  effective as (
    select r.user_id,
      case
        when r.updated_at > now() - interval '2 minutes' then r.status
        when r.updated_at > now() - interval '5 minutes' and r.status <> 'offline' then 'away'
        else 'offline'
      end as status
    from reports r
  )
  select fr.friend_id,
    coalesce((
      select e.status from effective e
      where e.user_id = fr.friend_id
      order by case e.status when 'focusing' then 0 when 'online' then 1 when 'away' then 2 else 3 end
      limit 1
    ), 'offline')
  from friends fr
  join public.friend_presence p on p.user_id = fr.friend_id and p.shares
  where not init_authorization.is_blocked_with(fr.friend_id);
$$;

revoke execute on function public.publish_device_presence(text, text) from public, anon, authenticated;
grant execute on function public.publish_device_presence(text, text) to authenticated;
