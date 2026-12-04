-- 0045: with auto-confirm, an email typed at sign-up is not proof of owning it. Discovery by email needs a Google or
-- Apple identity that verified the address, unless the owner switches trust_confirmed_email on. Disposable db only.
begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('a4500000-0000-4000-8000-00000000000a', 'asker45@example.com', now()),
  ('b4500000-0000-4000-8000-00000000000b', 'friend45@gmail.com', now()),     -- signed in with Google
  ('c4500000-0000-4000-8000-00000000000c', 'victim45@gmail.com', now()),     -- typed someone else's address (auto-confirmed)
  ('d4500000-0000-4000-8000-00000000000d', 'unverified45@gmail.com', now()); -- Google identity without email_verified
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
  (gen_random_uuid(), 'b4500000-0000-4000-8000-00000000000b', 'google', 'g-b45',
   '{"email": "Friend45@gmail.com", "email_verified": true, "sub": "g-b45"}', now(), now()),
  (gen_random_uuid(), 'c4500000-0000-4000-8000-00000000000c', 'email', 'c4500000-0000-4000-8000-00000000000c',
   '{"email": "victim45@gmail.com", "email_verified": true, "sub": "c4500000-0000-4000-8000-00000000000c"}', now(), now()),
  (gen_random_uuid(), 'd4500000-0000-4000-8000-00000000000d', 'google', 'g-d45',
   '{"email": "unverified45@gmail.com", "email_verified": false, "sub": "g-d45"}', now(), now());

set local role authenticated;
select set_config('request.jwt.claim.sub', 'b4500000-0000-4000-8000-00000000000b', true);
select public.set_discovery_settings(true, false);
select set_config('request.jwt.claim.sub', 'c4500000-0000-4000-8000-00000000000c', true);
select public.set_discovery_settings(true, false);
do $$ begin
  if (select "emailVerified" from public.my_discovery_settings()) then
    raise exception 'FAIL: an auto-confirmed address is reported as findable';
  end if;
  raise notice 'pass: the impersonator is told their email cannot be used for discovery';
end $$;
select set_config('request.jwt.claim.sub', 'd4500000-0000-4000-8000-00000000000d', true);
select public.set_discovery_settings(true, false);

select set_config('request.jwt.claim.sub', 'a4500000-0000-4000-8000-00000000000a', true);
do $$
declare
  ids uuid[];
begin
  select array_agg(id) into ids from public.match_contacts(array['friend45@gmail.com', 'victim45@gmail.com', 'unverified45@gmail.com'], null);
  if ids is distinct from array['b4500000-0000-4000-8000-00000000000b'::uuid] then
    raise exception 'FAIL: expected only the Google-verified account, got %', ids;
  end if;
  raise notice 'pass: only the address Google verified is matched (case-insensitive); typed and unverified ones are not';
end $$;

reset role;
create or replace function init_discovery.trusts_confirmed_email() returns boolean language sql immutable set search_path = '' as $f$ select true $f$;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a4500000-0000-4000-8000-00000000000a', true);
do $$
begin
  if (select count(*) from public.match_contacts(array['victim45@gmail.com'], null)) <> 1 then
    raise exception 'FAIL: with real confirmation switched on, a confirmed address should match';
  end if;
  raise notice 'pass: the owner switch restores confirmed-email matching once confirmation emails are real';
end $$;

do $$ begin
  perform init_discovery.email_is_proven('a4500000-0000-4000-8000-00000000000a', 'x@example.com');
  raise exception 'FAIL: API roles can call the private discovery functions';
exception when insufficient_privilege then
  raise notice 'pass: the private functions are not callable through the API';
end $$;

rollback;
