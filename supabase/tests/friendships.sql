begin;

insert into auth.users (id) values
  ('a7000000-0000-4000-8000-000000000001'),
  ('b7000000-0000-4000-8000-000000000002'),
  ('c7000000-0000-4000-8000-000000000003');

update public.profiles set handle = 'friend.sender' where id = 'a7000000-0000-4000-8000-000000000001';
update public.profiles set handle = 'friend.receiver' where id = 'b7000000-0000-4000-8000-000000000002';

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-000000000001', true);

do $$
declare
  peer uuid := 'b7000000-0000-4000-8000-000000000002';
begin
  if not exists (select 1 from public.search_friend_handles('friend.rec') where id = peer) then
    raise exception 'The receiver was missing from username search';
  end if;
  if not public.change_friendship(peer, 'request') then
    raise exception 'The sender could not request a friendship';
  end if;
  if public.change_friendship(peer, 'request') then
    raise exception 'A retry created another relationship';
  end if;
  if public.change_friendship(peer, 'accept') then
    raise exception 'The requester was able to accept their own request';
  end if;
  if (select status from public.list_friend_connections()) is distinct from 'outgoing' then
    raise exception 'The sender did not see the outgoing request';
  end if;
  if has_table_privilege(current_user, 'public.friendships', 'insert') then
    raise exception 'Direct friendship writes are available to API clients';
  end if;
end
$$;

select set_config('request.jwt.claim.sub', 'c7000000-0000-4000-8000-000000000003', true);
do $$
begin
  if exists (select 1 from public.list_friend_connections()) then
    raise exception 'An unrelated account can see the request';
  end if;
end
$$;

select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-000000000002', true);
do $$
declare
  sender uuid := 'a7000000-0000-4000-8000-000000000001';
begin
  if (select status from public.list_friend_connections()) is distinct from 'incoming' then
    raise exception 'The receiver did not see the incoming request';
  end if;
  if public.change_friendship(sender, 'request') then
    raise exception 'A reciprocal request created another relationship or accepted the first one';
  end if;
  if not public.change_friendship(sender, 'decline') then
    raise exception 'The receiver could not decline';
  end if;
end
$$;

select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-000000000001', true);
select public.change_friendship('b7000000-0000-4000-8000-000000000002', 'request');
select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-000000000002', true);
do $$
declare
  sender uuid := 'a7000000-0000-4000-8000-000000000001';
begin
  if not public.change_friendship(sender, 'accept') then
    raise exception 'The receiver could not accept';
  end if;
  if (select status from public.list_friend_connections()) is distinct from 'friends' then
    raise exception 'The receiver did not see the new friend';
  end if;
  if public.my_friend_presence_sharing() or public.publish_friend_presence('focusing') then
    raise exception 'Presence was shared before being enabled';
  end if;
  if not public.set_friend_presence_sharing(true) then
    raise exception 'The receiver could not enable presence';
  end if;
  if not public.publish_friend_presence('focusing') then
    raise exception 'The receiver could not publish presence';
  end if;
end
$$;

select set_config('request.jwt.claim.sub', 'c7000000-0000-4000-8000-000000000003', true);
do $$
begin
  if exists (select 1 from public.list_friend_presence()) then
    raise exception 'An unrelated account can see the presence field';
  end if;
end
$$;

select set_config('request.jwt.claim.sub', 'a7000000-0000-4000-8000-000000000001', true);
do $$
declare
  peer uuid := 'b7000000-0000-4000-8000-000000000002';
begin
  if (select status from public.list_friend_connections()) is distinct from 'friends' then
    raise exception 'The sender did not see the accepted friend';
  end if;
  if (select status from public.list_friend_presence()) is distinct from 'focusing' then
    raise exception 'The accepted friend could not see opted-in presence';
  end if;
  if not public.change_friendship(peer, 'remove') then
    raise exception 'The sender could not remove the relationship';
  end if;
  if exists (select 1 from public.list_friend_connections()) then
    raise exception 'The removed relationship was still visible';
  end if;
  if exists (select 1 from public.list_friend_presence()) then
    raise exception 'A former friend retained access to presence';
  end if;
end
$$;

insert into public.user_blocks (blocker_id, blocked_id)
values ('a7000000-0000-4000-8000-000000000001', 'b7000000-0000-4000-8000-000000000002');
select set_config('request.jwt.claim.sub', 'b7000000-0000-4000-8000-000000000002', true);
do $$
begin
  if exists (select 1 from public.search_friend_handles('friend.sender'))
     or public.change_friendship('a7000000-0000-4000-8000-000000000001', 'request') then
    raise exception 'A blocked user was able to find or request the blocker';
  end if;
end
$$;

rollback;
