-- Privacy review batch 2 (migration 0020): one named check per verified finding. Every check records a row in a temp
-- table instead of aborting, so a run on a schema without 0020 lists every flaw. Run on a disposable local database only.
begin;

create temp table chk (name text, ok boolean);
grant all on chk to public;

insert into auth.users (id) values
  ('a2000000-0000-4000-8000-00000000000a'), -- circle owner, holds the unlocks (A)
  ('b2000000-0000-4000-8000-00000000000b'), -- accepted friend of A (B)
  ('c2000000-0000-4000-8000-00000000000c'); -- stranger (C)

insert into public.friendships (requester_id, recipient_id, accepted_at) values
  ('a2000000-0000-4000-8000-00000000000a', 'b2000000-0000-4000-8000-00000000000b', now());
insert into public.circles (id, owner_id, name, visibility) values
  ('f2100000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-00000000000a', 'Batch two circle', 'private');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);

-- H1: friends -> private -> the server row reads private, and the friend can no longer see it --------------------------
do $$
declare
  status text;
  visible_before int;
  visible_after int;
  narrowed boolean;
begin
  status := public.submit_achievement_unlock('first-goal', 'unlock:first-goal', now(), 'friends', 1);
  insert into chk values ('H1 unlock accepted as friends', status = 'accepted');
  perform set_config('request.jwt.claim.sub', 'b2000000-0000-4000-8000-00000000000b', true);
  select count(*) into visible_before from public.user_achievements where achievement_id = 'first-goal';
  perform set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
  narrowed := public.set_achievement_visibility('first-goal', 'private');
  insert into chk values ('H1 set_achievement_visibility narrows a held unlock',
    narrowed and (select u.visibility from public.user_achievements u where u.user_id = 'a2000000-0000-4000-8000-00000000000a'
                  and u.achievement_id = 'first-goal') = 'private');
  perform set_config('request.jwt.claim.sub', 'b2000000-0000-4000-8000-00000000000b', true);
  select count(*) into visible_after from public.user_achievements where achievement_id = 'first-goal';
  insert into chk values ('H1 the friend saw it before and cannot see it after', visible_before = 1 and visible_after = 0);
  perform set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
  insert into chk values ('H1 no row, no change (and no row is created)',
    not public.set_achievement_visibility('at-peace', 'private')
    and not exists (select 1 from public.user_achievements u where u.achievement_id = 'at-peace'));
  insert into chk values ('H1 unknown visibility refused', not public.set_achievement_visibility('first-goal', 'everyone'));
  perform set_config('request.jwt.claim.sub', 'c2000000-0000-4000-8000-00000000000c', true);
  insert into chk values ('H1 another person cannot change it', not public.set_achievement_visibility('first-goal', 'friends'));
  perform set_config('request.jwt.claim.sub', 'a2000000-0000-4000-8000-00000000000a', true);
  insert into chk values ('H1 still private after the stranger tried',
    (select u.visibility from public.user_achievements u where u.user_id = 'a2000000-0000-4000-8000-00000000000a'
     and u.achievement_id = 'first-goal') = 'private');
end;
$$;
do $$
begin
  insert into chk values ('H1 not executable by anon',
    not has_function_privilege('anon', 'public.set_achievement_visibility(text, text)', 'execute'));
  insert into chk values ('H1 not executable by public',
    not has_function_privilege('public', 'public.set_achievement_visibility(text, text)', 'execute'));
end;
$$;

-- M9: an achievement event needs a held, non-health, non-private unlock -----------------------------------------------
do $$
declare ok boolean;
begin
  -- A holds first-goal as private: refused.
  ok := not public.publish_circle_activity('c2200000-0000-4000-8000-000000000001', 'f2100000-0000-4000-8000-000000000001', 'achievement_unlocked',
    'ach-1', null, 'Forged title', null, 'first-goal', now());
  insert into chk values ('M9 private unlock cannot be published', ok);
  -- No unlock held at all: refused.
  ok := not public.publish_circle_activity('c2200000-0000-4000-8000-000000000002', 'f2100000-0000-4000-8000-000000000001', 'achievement_unlocked',
    'ach-2', null, 'Forged title', null, 'first-circle', now());
  insert into chk values ('M9 an unlock the server does not hold cannot be published', ok);
  -- Health-derived, even when widened: refused.
  perform public.submit_achievement_unlock('at-peace', 'unlock:at-peace', now(), 'friends', 1);
  ok := not public.publish_circle_activity('c2200000-0000-4000-8000-000000000003', 'f2100000-0000-4000-8000-000000000001', 'achievement_unlocked',
    'ach-3', null, 'At Peace', null, 'at-peace', now());
  insert into chk values ('M9 health-derived unlock cannot be published', ok);
  -- Held and shared: accepted, with the catalog's title.
  perform public.set_achievement_visibility('first-goal', 'friends');
  ok := public.publish_circle_activity('c2200000-0000-4000-8000-000000000004', 'f2100000-0000-4000-8000-000000000001', 'achievement_unlocked',
    'ach-4', null, 'Forged title', null, 'first-goal', now());
  insert into chk values ('M9 a shared, held, non-health unlock is published', ok);
  insert into chk values ('M9 the title is the catalog title',
    (select e.title from public.circle_activity_events e where e.id = 'c2200000-0000-4000-8000-000000000004') = 'First step');
end;
$$;

-- M8: ranking refused for body-related wording ----------------------------------------------------------------------
do $$
declare refused boolean;
begin
  refused := false;
  begin
    refused := not public.create_group_commitment('c2300000-0000-4000-8000-000000000001', 'Lose weight', '', 'competitive', 'healthkit.steps',
      '{}', '{fitness}', 'f2100000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'amount', true, null);
  exception when others then refused := true;
  end;
  insert into chk values ('M8 competitive "Lose weight" refused', refused);
  refused := false;
  begin
    refused := not public.create_group_commitment('c2300000-0000-4000-8000-000000000002', 'Steps race', '16:8 fasting week', 'competitive',
      'healthkit.steps', '{}', '{fitness}', 'f2100000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date, current_date + 10,
      'UTC', 'amount', true, null);
  exception when others then refused := true;
  end;
  insert into chk values ('M8 competitive with fasting in the detail refused', refused);
  insert into chk values ('M8 an ordinary competitive steps commitment is still allowed',
    public.create_group_commitment('c2300000-0000-4000-8000-000000000003', 'Breakfast walk race', '', 'competitive', 'healthkit.steps',
      '{}', '{fitness}', 'f2100000-0000-4000-8000-000000000001', 0, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'amount', true, null));
  insert into chk values ('M8 a together commitment is not blocked by the screen',
    public.create_group_commitment('c2300000-0000-4000-8000-000000000004', 'Lose weight together', '', 'together', 'healthkit.steps',
      '{weight_loss}', '{fitness}', 'f2100000-0000-4000-8000-000000000001', 100, 'overall', 10, 1, current_date, current_date + 10, 'UTC', 'amount', false, null));
end;
$$;

-- L5: the server's classes are the app's for rings, insights and per-kind workouts -------------------------------------
do $$
begin
  insert into chk values ('L5 rings are classed like the app (move/stand personal, exercise/closed collective)',
    (select sharing from public.tracking_source_classes where source = 'healthkit.ring-move') = 'personal_only'
    and (select sharing from public.tracking_source_classes where source = 'healthkit.ring-stand') = 'personal_only'
    and (select sharing from public.tracking_source_classes where source = 'healthkit.ring-exercise') = 'collective_only'
    and (select sharing from public.tracking_source_classes where source = 'healthkit.rings-closed') = 'collective_only');
  insert into chk values ('L5 insights are personal only',
    (select count(*) from public.tracking_source_classes where source like 'healthkit.insight.%' and sharing = 'personal_only') = 3);
  insert into chk values ('L5 per-kind workouts are listed as rankable',
    (select count(*) from public.tracking_source_classes where source like 'healthkit.workouts.%' and sharing = 'competitive_eligible') = 6);
end;
$$;

do $$
declare bad text;
begin
  select string_agg(name, E'\n  ') into bad from chk where not ok;
  if bad is not null then
    raise exception E'privacy_review_batch2 FAILED:\n  %', bad;
  end if;
  raise notice 'privacy_review_batch2: % checks, all passed', (select count(*) from chk);
end;
$$;

rollback;
\echo 'privacy_review_batch2: all checks passed'
