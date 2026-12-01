-- Direct messages (migration 0014): friends only, readable only by the two, blocks, retries.
-- Run on a disposable local database only.
begin;

insert into auth.users (id) values
  ('a5100000-0000-4000-8000-00000000000a'),
  ('b5100000-0000-4000-8000-00000000000b'),
  ('c5100000-0000-4000-8000-00000000000c');
insert into public.friendships (requester_id, recipient_id, accepted_at)
values ('a5100000-0000-4000-8000-00000000000a', 'b5100000-0000-4000-8000-00000000000b', now());

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a5100000-0000-4000-8000-00000000000a', true);
do $$
declare
  conversation uuid;
begin
  conversation := public.direct_conversation_with('b5100000-0000-4000-8000-00000000000b');
  if conversation is null then raise exception 'friends could not start a conversation'; end if;
  if public.direct_conversation_with('b5100000-0000-4000-8000-00000000000b') <> conversation then
    raise exception 'a pair should have one conversation';
  end if;
  if public.direct_conversation_with('c5100000-0000-4000-8000-00000000000c') is not null then
    raise exception 'a conversation with a non-friend was created';
  end if;
  if not public.send_direct_message(conversation, 'd5100000-0000-4000-8000-000000000001', 'Lock in at 7?') then
    raise exception 'a friend could not send';
  end if;
  perform public.send_direct_message(conversation, 'd5100000-0000-4000-8000-000000000001', 'Lock in at 7?');
  if (select count(*) from public.direct_messages) <> 1 then raise exception 'a retried message was stored twice'; end if;
  if public.send_direct_message(conversation, gen_random_uuid(), '   ') then raise exception 'an empty message was sent'; end if;
  begin
    insert into public.direct_messages (id, conversation_id, sender_id, body)
    values (gen_random_uuid(), conversation, 'b5100000-0000-4000-8000-00000000000b', 'forged');
    raise exception 'messages can be written directly, as someone else';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- B reads it; C sees nothing and can't send into it.
select set_config('request.jwt.claim.sub', 'b5100000-0000-4000-8000-00000000000b', true);
do $$
begin
  if (select "lastBody" from public.list_direct_conversations()) <> 'Lock in at 7?' then
    raise exception 'the friend cannot read the conversation';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'c5100000-0000-4000-8000-00000000000c', true);
do $$
begin
  if exists (select from public.direct_messages) or exists (select from public.list_direct_conversations()) then
    raise exception 'an outsider can read a conversation';
  end if;
  if public.send_direct_message((select id from public.direct_conversations limit 1), gen_random_uuid(), 'hi') then
    raise exception 'an outsider sent into a conversation';
  end if;
end;
$$;

-- The friendship ends: history stays, sending stops.
reset role;
delete from public.friendships;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a5100000-0000-4000-8000-00000000000a', true);
do $$
begin
  if not exists (select from public.list_direct_conversations()) then raise exception 'history disappeared with the friendship'; end if;
  if public.send_direct_message((select id from public.list_direct_conversations() limit 1), gen_random_uuid(), 'still there?') then
    raise exception 'sent after the friendship ended';
  end if;
end;
$$;

-- B blocks A: neither sees the conversation.
select set_config('request.jwt.claim.sub', 'b5100000-0000-4000-8000-00000000000b', true);
insert into public.user_blocks (blocker_id, blocked_id) values ('b5100000-0000-4000-8000-00000000000b', 'a5100000-0000-4000-8000-00000000000a');
do $$
begin
  if exists (select from public.list_direct_conversations()) or exists (select from public.direct_messages) then
    raise exception 'the blocker still sees the conversation';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'a5100000-0000-4000-8000-00000000000a', true);
do $$
begin
  if exists (select from public.list_direct_conversations()) then raise exception 'the blocked person still sees the conversation'; end if;
end;
$$;

reset role;
set local role anon;
do $$
begin
  begin
    perform public.list_direct_conversations();
    raise exception 'the anonymous role can list conversations';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
rollback;
\echo 'direct_messages: all checks passed'
