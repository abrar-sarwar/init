-- 0014_direct_messages.sql
-- One-to-one messages between friends. Additive; not applied to any hosted database.
--
-- * Only two accepted friends can start a conversation and send in it. If the friendship ends,
--   nothing new can be sent; the history stays readable to the two of them.
-- * A block between the two stops sending and hides the conversation from both, without telling
--   the blocked person.
-- * Messages are written only through send_direct_message(), as the caller, with the server's time.
--   The client chooses each message's id, so a retried send stores it once.
-- * Only the two people in a conversation can read it. Nobody else, including the anonymous role.

create table public.direct_conversations (
  id uuid primary key default gen_random_uuid(),
  -- The pair is stored in a fixed order, so there is one conversation per pair.
  user_low uuid not null references public.profiles (id) on delete cascade,
  user_high uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint direct_conversations_order check (user_low < user_high),
  constraint direct_conversations_pair unique (user_low, user_high)
);

create table public.direct_messages (
  id uuid primary key,
  conversation_id uuid not null references public.direct_conversations (id) on delete cascade,
  sender_id uuid not null references public.profiles (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  sent_at timestamptz not null default clock_timestamp()
);
create index direct_messages_conversation_idx on public.direct_messages (conversation_id, sent_at);

alter table public.direct_conversations enable row level security;
alter table public.direct_messages enable row level security;
revoke all on table public.direct_conversations from public, anon, authenticated;
revoke all on table public.direct_messages from public, anon, authenticated;
grant select on table public.direct_conversations to authenticated;
grant select on table public.direct_messages to authenticated;

create function init_authorization.is_in_conversation(conversation uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.direct_conversations c
    where c.id = conversation and (select auth.uid()) in (c.user_low, c.user_high)
      and not init_authorization.is_blocked_with(case when c.user_low = (select auth.uid()) then c.user_high else c.user_low end)
  );
$$;
revoke execute on function init_authorization.is_in_conversation(uuid) from public, anon, authenticated;
grant execute on function init_authorization.is_in_conversation(uuid) to authenticated;

create policy "direct conversations: the two people in it"
  on public.direct_conversations for select to authenticated using (init_authorization.is_in_conversation(id));
create policy "direct messages: the two people in the conversation"
  on public.direct_messages for select to authenticated using (init_authorization.is_in_conversation(conversation_id));

-- The conversation with a friend, created on first use. Null when they aren't a friend.
create function public.direct_conversation_with(other uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  low uuid := least(me, other);
  high uuid := greatest(me, other);
  found_id uuid;
begin
  if me is null or other is null or me = other or init_authorization.is_blocked_with(other) then
    return null;
  end if;
  select c.id into found_id from public.direct_conversations c where c.user_low = low and c.user_high = high;
  if found_id is not null then
    return found_id;
  end if;
  if not exists (
    select 1 from public.friendships f where f.accepted_at is not null
      and ((f.requester_id = me and f.recipient_id = other) or (f.recipient_id = me and f.requester_id = other))
  ) then
    return null;
  end if;
  insert into public.direct_conversations (user_low, user_high) values (low, high)
  on conflict (user_low, user_high) do nothing;
  select c.id into found_id from public.direct_conversations c where c.user_low = low and c.user_high = high;
  return found_id;
end;
$$;

create function public.send_direct_message(conversation uuid, message_id uuid, message_body text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  other uuid;
begin
  select case when c.user_low = me then c.user_high else c.user_low end into other
  from public.direct_conversations c where c.id = conversation and me in (c.user_low, c.user_high);
  if other is null or init_authorization.is_blocked_with(other)
     or char_length(btrim(coalesce(message_body, ''))) not between 1 and 1000 then
    return false;
  end if;
  -- Sending needs the friendship to still be there.
  if not exists (
    select 1 from public.friendships f where f.accepted_at is not null
      and ((f.requester_id = me and f.recipient_id = other) or (f.recipient_id = me and f.requester_id = other))
  ) then
    return false;
  end if;
  insert into public.direct_messages (id, conversation_id, sender_id, body)
  values (message_id, conversation, me, btrim(message_body))
  on conflict (id) do nothing;
  return exists (select 1 from public.direct_messages m where m.id = message_id and m.sender_id = me);
end;
$$;

-- The caller's conversations, newest first, with the other person and the last message.
create function public.list_direct_conversations()
returns table (id uuid, "otherID" uuid, "otherName" text, "otherHandle" text, "lastBody" text, "lastAt" timestamptz, "lastSender" uuid)
language sql stable security definer set search_path = ''
as $$
  select c.id, p.id, p.display_name, p.handle, m.body, m.sent_at, m.sender_id
  from public.direct_conversations c
  join public.public_profiles p on p.id = case when c.user_low = (select auth.uid()) then c.user_high else c.user_low end
  left join lateral (
    select dm.body, dm.sent_at, dm.sender_id from public.direct_messages dm
    where dm.conversation_id = c.id order by dm.sent_at desc limit 1
  ) m on true
  where init_authorization.is_in_conversation(c.id)
  order by coalesce(m.sent_at, c.created_at) desc;
$$;

revoke execute on function public.direct_conversation_with(uuid) from public, anon, authenticated;
revoke execute on function public.send_direct_message(uuid, uuid, text) from public, anon, authenticated;
revoke execute on function public.list_direct_conversations() from public, anon, authenticated;
grant execute on function public.direct_conversation_with(uuid) to authenticated;
grant execute on function public.send_direct_message(uuid, uuid, text) to authenticated;
grant execute on function public.list_direct_conversations() to authenticated;
