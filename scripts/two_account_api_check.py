#!/usr/bin/env python3
"""Two-account (plus a stranger) API verification against a LOCAL Supabase CLI stack.

Real GoTrue sessions, requests through Kong with the publishable key and each user's own JWT. The service role is
never used by the clients. Two steps are impossible for a client and are done as the database owner through
`docker exec ... psql` on this stack's own db container, and are labelled HARNESS in the output:
  * time travel (backdating a commitment so its days are old enough to count for circle achievements);
  * granting a growth-sourced profile frame (no client path exists: ADR 0020).

usage: scripts/two-account-api-check.sh <supabase-project-dir> [--markdown out.md]
Refuses any API URL that is not http://127.0.0.1:<port>. Tokens are never printed."""
import datetime
import json
import re
import subprocess
import sys
import uuid

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from stack_client import Session, local_stack  # noqa: E402

PROJECT = sys.argv[1]
MARKDOWN = sys.argv[sys.argv.index("--markdown") + 1] if "--markdown" in sys.argv else None
API, KEY = local_stack(PROJECT)
PASSWORD = "local-verify-1"
RESULTS = []


def short(body, n=160):
    text = json.dumps(body, default=str)
    return text if len(text) <= n else text[:n] + "..."


def check(name, ok, status, detail=""):
    RESULTS.append((name, bool(ok), status, detail))
    print(("PASS  " if ok else "FAIL  ") + name + "  [HTTP %s]  %s" % (status, detail))


def db_container():
    env = subprocess.run(["supabase", "status", "-o", "env"], cwd=PROJECT, capture_output=True, text=True).stdout
    port = re.search(r'^DB_URL="?postgresql://[^:]+:[^@]+@127\.0\.0\.1:(\d+)/', env, re.M).group(1)
    names = subprocess.run(["docker", "ps", "--format", "{{.Names}} {{.Ports}}"], capture_output=True, text=True).stdout
    for line in names.splitlines():
        if ":%s->5432" % port in line:
            return line.split()[0]
    raise SystemExit("no db container for port " + port)


DB = db_container()


def sql(statement):
    out = subprocess.run(["docker", "exec", "-i", DB, "psql", "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1", "-U", "supabase_admin", "-d", "postgres"],
                         input=statement, capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit("harness sql failed: " + out.stderr[:300])
    return out.stdout.strip()


run = uuid.uuid4().hex[:6]
today = datetime.date.today()


def account(label):
    s = Session(API, KEY, "%s-%s@verify.local" % (label, run), PASSWORD)  # fresh accounts every run
    status = s.sign_up()
    handle = "%s%s" % (label, run)
    st, body = s.rpc("save_own_profile", {"descriptor": {"id": s.uid, "handle": handle, "displayName": label.title(), "interests": ["education"],
        "participation": "withFriends", "onboardingCompletedAt": "2026-12-01T00:00:00Z", "showsMiloToOthers": True}})
    return s, status, st, body


def commitment(owner, cid, title, mode, source, categories, circle, target, daily, first, last, sharing, consent=False):
    return owner.rpc("create_group_commitment", {"commitment_id": cid, "commitment_title": title, "commitment_detail": "", "commitment_mode": mode,
        "metric_source": source, "metric_tags": [], "metric_categories": categories, "commitment_circle": circle, "shared_target": target,
        "period": "overall", "daily": daily, "rest_days": 1, "first_day": str(first), "last_day": str(last), "member_zone": "UTC",
        "member_sharing": sharing, "member_consent": consent, "member_target": None})


def join(user, cid, sharing):
    return user.rpc("join_group_commitment", {"challenge_ref": cid, "member_zone": "UTC", "member_sharing": sharing, "member_consent": False, "member_target": None})


# 1. Sign up and profiles -------------------------------------------------------------------------------------------
alex, s1, p1, _ = account("alex")
bea, s2, p2, _ = account("bea")
cam, s3, p3, _ = account("cam")
check("sign up / sign in Alex, Bea, Cam (real GoTrue)", all(x == 200 for x in (s1, s2, s3)) and all([alex.uid, bea.uid, cam.uid]), "%s/%s/%s" % (s1, s2, s3))
check("save_own_profile for all three", all(x == 200 for x in (p1, p2, p3)), "%s/%s/%s" % (p1, p2, p3))
st, body = bea.select("public_profiles?select=handle&id=eq." + alex.uid)
check("Bea reads Alex's public profile (any signed-in user)", st == 200 and len(body) == 1, st, short(body))
st, body = bea.select("profiles?select=id&id=eq." + alex.uid)
check("Bea cannot read Alex's private profile row", st == 200 and body == [], st, short(body))

# 2. Friendship, circle, join ----------------------------------------------------------------------------------------
st1, r1 = alex.rpc("change_friendship", {"other": bea.uid, "action": "request"})
st2, r2 = bea.rpc("change_friendship", {"other": alex.uid, "action": "accept"})
check("Alex and Bea become friends", (st1, st2, r1, r2) == (200, 200, True, True), "%s/%s" % (st1, st2))
circle = str(uuid.uuid4())
st, body = alex.insert("circles", {"id": circle, "owner_id": alex.uid, "name": "Verify crew " + run, "visibility": "request_only", "focus_categories": ["education"]})
check("Alex creates a circle", st == 201, st)
st, body = cam.insert("circle_join_requests", {"circle_id": circle, "user_id": cam.uid})
check("Cam (stranger) may request but is not a member (request only)", st == 201, st)
st, body = alex.select("circle_join_requests?select=user_id&circle_id=eq." + circle + "&user_id=eq." + cam.uid)
cam_req_seen = st == 200 and len(body) == 1
st, _ = bea.insert("circle_join_requests", {"circle_id": circle, "user_id": bea.uid})
bea_req = st
st, body = alex.patch("circle_join_requests?circle_id=eq.%s&user_id=eq.%s" % (circle, bea.uid), {"status": "approved"})
approve = (st, len(body or []))
st, body = bea.insert("circle_members", {"circle_id": circle, "user_id": bea.uid, "role": "member"})
check("Bea requests, Alex approves, Bea joins the circle", (bea_req, approve, st) == (201, (200, 1), 201) and cam_req_seen, "%s/%s/%s" % (bea_req, approve[0], st))
# Cam's pending request is withdrawn so Cam stays a stranger for every later check.
cam._call("DELETE", "/rest/v1/circle_join_requests?circle_id=eq.%s&user_id=eq.%s" % (circle, cam.uid))
st, body = cam.select("circles?select=id&id=eq." + circle)
st2, mem = cam.select("circle_members?select=user_id&circle_id=eq." + circle)
check("Cam sees the request-only circle row (discoverable by design) but none of its members", (st, len(body), mem) == (200, 1, []), "%s/%s" % (st, st2), short(mem))

# 3. Together commitment: invitation, accept, contributions ----------------------------------------------------------
tog = str(uuid.uuid4())
st, body = commitment(alex, tog, "Walk together", "together", None, ["other"], circle, 50, 5, today - datetime.timedelta(days=8), today + datetime.timedelta(days=10), "amount")
check("Alex creates a TOGETHER commitment in the circle", (st, body) == (200, True), st, short(body))
st, body = bea.rpc("list_my_commitment_invitations")
check("Bea sees the invitation (names Alex)", st == 200 and len(body) == 1 and body[0]["id"] == tog and body[0]["invitedByName"] == "Alex", st, short(body))
st, body = cam.rpc("list_my_commitment_invitations")
check("Cam sees no invitation", st == 200 and body == [], st, short(body))
st, body = cam.rpc("list_group_commitments")
check("Cam lists no commitments", st == 200 and body == [], st, short(body))
st, body = join(bea, tog, "completion_only")
check("Bea accepts (amounts withheld: completion only)", (st, body) == (200, True), st, short(body))
st, body = cam.rpc("join_group_commitment", {"challenge_ref": tog, "member_zone": "UTC", "member_sharing": "amount", "member_consent": False, "member_target": None})
check("Cam cannot join the circle's commitment", (st, body) == (200, False), st, short(body))

sql("update public.group_challenges set created_at = now() - interval '12 days' where id = '%s'; "
    "update public.challenge_members set joined_at = now() - interval '11 days' where challenge_id = '%s';" % (tog, tog))
print("HARNESS: backdated the commitment 12 days (database owner, not a client)")
ok_all = True
statuses = set()
for d in range(7, 2, -1):
    day = str(today - datetime.timedelta(days=d))
    st, a_ok = alex.rpc("record_commitment_contribution", {"challenge_ref": tog, "for_day": day, "day_value": 5, "day_completed": True})
    statuses.add(st); ok_all &= a_ok is True
    if d == 4:
        st, rev = alex.rpc("record_commitment_contribution", {"challenge_ref": tog, "for_day": str(today - datetime.timedelta(days=6)), "day_value": 7, "day_completed": True})
        check("Alex revises an earlier day (replaces it)", (st, rev) == (200, True), st, short(rev))
    st, b_ok = bea.rpc("record_commitment_contribution", {"challenge_ref": tog, "for_day": day, "day_value": 5, "day_completed": True})
    statuses.add(st); ok_all &= b_ok is True
check("both contribute five derived daily values", ok_all and statuses == {200}, 200)
st, rows = alex.rpc("list_commitment_contributions", {"challenge_ref": tog})
alex_rows = [r for r in rows if r["userID"] == alex.uid]
bea_rows = [r for r in rows if r["userID"] == bea.uid]
check("revision kept five rows for Alex, the revised day reads 7", len(alex_rows) == 5 and sorted(r["value"] for r in alex_rows)[-1] == 7, st, short([r["value"] for r in alex_rows]))
check("Bea's amounts stay hidden from Alex (completion only: value 0, completed true)", len(bea_rows) == 5 and all(r["value"] == 0 and r["completed"] for r in bea_rows), st, short([(r["value"], r["completed"]) for r in bea_rows]))
st, rows_b = bea.rpc("list_commitment_contributions", {"challenge_ref": tog})
check("Bea sees Alex's amounts (he chose to share) and her own", [r["value"] for r in rows_b if r["userID"] == alex.uid].count(5) >= 4 and all(r["value"] == 5 for r in rows_b if r["userID"] == bea.uid), st)
st, total_b = bea.rpc("commitment_total", {"challenge_ref": tog})
st2, total_a = alex.rpc("commitment_total", {"challenge_ref": tog})
check("shared total: Bea reads 52; Alex reads only 'target reached' (50) because Bea's amounts are withheld and only two contribute", (total_b, total_a) == (52, 50) and st == st2 == 200, st, "bea=%s alex=%s" % (total_b, total_a))
st, tot_c = cam.rpc("commitment_total", {"challenge_ref": tog})
check("Cam (stranger) reads no total", (st, tot_c) == (200, None), st, short(tot_c))
st, rows_c = cam.rpc("list_commitment_contributions", {"challenge_ref": tog})
check("Cam reads no contributions", (st, rows_c) == (200, []), st)
st, parts = cam.rpc("list_commitment_participants", {"challenge_ref": tog})
check("Cam reads no participants", (st, parts) == (200, []), st)
st, body = bea.rpc("record_commitment_contribution", {"challenge_ref": tog, "for_day": str(today - datetime.timedelta(days=1)), "day_value": 5, "day_completed": True})
check("a finished (target reached) commitment takes no more days", (st, body) == (200, False), st, short(body))

# Refused personal-only amount, consent-withheld ranking ---------------------------------------------------------------
slp = str(uuid.uuid4())
st, body = commitment(alex, slp, "Rest well", "sideBySide", "healthkit.sleep", ["sleep"], circle, 0, 1, today - datetime.timedelta(days=3), today + datetime.timedelta(days=5), "completion_only")
st2, amount = alex.rpc("record_commitment_contribution", {"challenge_ref": slp, "for_day": str(today), "day_value": 7, "day_completed": True})
st3, flag = alex.rpc("record_commitment_contribution", {"challenge_ref": slp, "for_day": str(today), "day_value": 0, "day_completed": True})
check("personal-only metric: an amount is refused, a bare 'kept it' is accepted", (body, amount, flag) == (True, False, True), "%s/%s" % (st2, st3), "amount=%s completion=%s" % (amount, flag))
rank = str(uuid.uuid4())
st, body = commitment(alex, rank, "Steps showdown", "competitive", "healthkit.steps", ["fitness"], circle, 0, 100, today - datetime.timedelta(days=1), today + datetime.timedelta(days=5), "completion_only", consent=False)
st2, rec = alex.rpc("record_commitment_contribution", {"challenge_ref": rank, "for_day": str(today), "day_value": 50, "day_completed": True})
check("ranking without the member's consent records nothing", (body, rec) == (True, False), st2, short(rec))
st, body = commitment(bea, str(uuid.uuid4()), "Bea ranks", "competitive", "healthkit.steps", ["fitness"], circle, 0, 100, today, today + datetime.timedelta(days=5), "amount", consent=True)
check("a plain member cannot start a ranking", (st, body) == (200, False), st, short(body))
st, body = commitment(alex, str(uuid.uuid4()), "Lose weight together", "competitive", "healthkit.steps", ["fitness"], circle, 0, 100, today, today + datetime.timedelta(days=5), "amount", consent=True)
check("a ranking of a body-weight style title is refused (400, check violation)", st == 400, st, short(body, 120))

# 4. Circle achievements -------------------------------------------------------------------------------------------------
st, n = alex.rpc("evaluate_circle_achievements", {"circle": circle})
check("Alex evaluates circle achievements (server side; the automatic post-contribution run is throttled to once a minute, so this one finds the unlock)", st == 200 and isinstance(n, int) and n >= 0, st, "new=%s" % n)
st, ov_a = alex.rpc("circle_achievement_overview", {"for_circle": circle})
st2, ov_b = bea.rpc("circle_achievement_overview", {"for_circle": circle})
ids_a = [u["achievement_id"] for u in ov_a[0]["unlocks"]] if ov_a else []
ids_b = [u["achievement_id"] for u in ov_b[0]["unlocks"]] if ov_b else []
check("'First one together' appears for BOTH members", "circle-first-commitment" in ids_a and ids_a == ids_b, "%s/%s" % (st, st2), "alex=%s bea=%s" % (ids_a, ids_b))
st, rows = cam.select("circle_achievements?select=achievement_id&circle_id=eq." + circle)
st2, ov_c = cam.rpc("circle_achievement_overview", {"for_circle": circle})
st3, ev_c = cam.rpc("evaluate_circle_achievements", {"circle": circle})
check("Cam (stranger) cannot read it, see an overview, or evaluate", (st, rows, st2, ov_c, st3, ev_c) == (200, [], 200, [], 200, None), "%s/%s/%s" % (st, st2, st3))

solo = str(uuid.uuid4())
st, _ = alex.insert("circles", {"id": solo, "owner_id": alex.uid, "name": "Solo " + run, "visibility": "private"})
sc = str(uuid.uuid4())
commitment(alex, sc, "Alone", "together", None, ["other"], solo, 10, 5, today - datetime.timedelta(days=8), today + datetime.timedelta(days=5), "amount")
sql("update public.group_challenges set created_at = now() - interval '12 days' where id = '%s'; update public.challenge_members set joined_at = now() - interval '11 days' where challenge_id = '%s';" % (sc, sc))
for d in (7, 6, 5, 4, 3):
    alex.rpc("record_commitment_contribution", {"challenge_ref": sc, "for_day": str(today - datetime.timedelta(days=d)), "day_value": 5, "day_completed": True})
st, n = alex.rpc("evaluate_circle_achievements", {"circle": solo})
st2, rows = alex.select("circle_achievements?select=achievement_id&circle_id=eq." + solo)
check("a solo contributor cannot unlock a circle achievement, however many days", (st, n, rows) == (200, 0, []), "%s/%s" % (st, st2), "new=%s rows=%s" % (n, rows))

# 5. Personal achievements and rewards -----------------------------------------------------------------------------------
st, r = cam.rpc("submit_achievement_unlock", {"achievement": "first-circle", "key": "unlock:first-circle", "unlocked": None, "unlock_visibility": "friends", "version": 1})
check("Cam (in no circle) cannot unlock 'first-circle'", (st, r) == (200, "rejected"), st, short(r))
selfch = str(uuid.uuid4())
now = datetime.datetime.utcnow()
fmt = "%Y-%m-%dT%H:%M:%SZ"
st0, backdated = cam.rpc("create_group_challenge", {"challenge_id": str(uuid.uuid4()), "challenge_title": "Backdated", "challenge_detail": "", "challenge_kind": "collective",
    "challenge_measure": {"unit": "x"}, "challenge_target": 1, "challenge_categories": [], "challenge_circle": None,
    "starts": (now - datetime.timedelta(days=2)).strftime(fmt), "ends": (now + datetime.timedelta(days=5)).strftime(fmt)})
check("a backdated challenge cannot be created (0019 M1)", (st0, backdated) == (200, False), st0, short(backdated))
st0, ok = cam.rpc("create_group_challenge", {"challenge_id": selfch, "challenge_title": "My own", "challenge_detail": "", "challenge_kind": "collective",
    "challenge_measure": {"unit": "x"}, "challenge_target": 1, "challenge_categories": [], "challenge_circle": None,
    "starts": now.strftime(fmt), "ends": (now + datetime.timedelta(days=2)).strftime(fmt)})
cam.rpc("record_challenge_contribution", {"challenge_ref": selfch, "entry": str(uuid.uuid4()), "entry_amount": 5, "entry_recorded_at": now.strftime(fmt)})
res = []
for ach in ("challenge-finisher", "pod-power"):
    st, r = cam.rpc("submit_achievement_unlock", {"achievement": ach, "key": "unlock:" + ach, "unlocked": None, "unlock_visibility": "friends", "version": 1})
    res.append(r)
check("a self-made solo challenge cannot forge 'challenge-finisher' or 'pod-power'", res == ["rejected", "rejected"] and ok is True, st, short(res))
st, r = alex.rpc("submit_achievement_unlock", {"achievement": "first-circle", "key": "unlock:first-circle", "unlocked": None, "unlock_visibility": "friends", "version": 1})
check("Alex (in a circle) unlocks the server-eligible 'first-circle'", (st, r) == (200, "accepted"), st, short(r))
key = "grant:accessory:sunglasses:achievement:first-circle"
st, r1 = alex.rpc("claim_reward", {"reward": "accessory:sunglasses", "grant_key": key})
st2, r2 = alex.rpc("claim_reward", {"reward": "accessory:sunglasses", "grant_key": key})
st3, inv = alex.select("cosmetic_inventory?select=cosmetic_ref&cosmetic_ref=eq.accessory:sunglasses")
check("claim_reward grants exactly once (granted, then already; one inventory row)", (r1, r2, len(inv)) == ("granted", "already", 1), "%s/%s/%s" % (st, st2, st3), "%s,%s" % (r1, r2))
st, r = bea.rpc("claim_reward", {"reward": "accessory:sunglasses", "grant_key": key})
check("Bea cannot claim a reward she holds no unlock for", (st, r) == (200, "rejected"), st, short(r))

# 6. Profile cosmetics -----------------------------------------------------------------------------------------------------
st, r = alex.rpc("claim_reward", {"reward": "profileframe:leaf", "grant_key": "grant:profileframe:leaf:growth:3"})
st2, e = alex.rpc("set_profile_cosmetics", {"frame_id": "profileframe:leaf", "banner_id": None})
check("FINDING F1: no client path owns a profile frame (growth source is never granted; claim rejected, equip refused)", (r, e) == ("rejected", False), "%s/%s" % (st, st2), "claim=%s equip=%s" % (r, e))
sql("insert into public.cosmetic_inventory (user_id, cosmetic_ref, source_type, source_ref, grant_key) values ('%s', 'profileframe:leaf', 'growth', '3', 'grant:profileframe:leaf:growth:3');" % alex.uid)
print("HARNESS: granted Alex profileframe:leaf in cosmetic_inventory (database owner)")
st, e = alex.rpc("set_profile_cosmetics", {"frame_id": "profileframe:leaf", "banner_id": None})
check("Alex equips the owned frame", (st, e) == (200, True), st, short(e))
st, e = alex.rpc("set_profile_cosmetics", {"frame_id": "profileframe:bloom", "banner_id": None})
check("equipping an unowned frame is refused", (st, e) == (200, False), st, short(e))
st, w = alex.patch("profiles?id=eq." + alex.uid, {"equipped_frame_id": "profileframe:bloom"})
check("a direct write of the equipped column is refused (column grants)", st in (401, 403), st, short(w, 100))
st, rb = bea.select("public_profiles?select=equipped_frame_id&id=eq." + alex.uid)
st2, rc = cam.select("public_profiles?select=equipped_frame_id&id=eq." + alex.uid)
check("Bea (friend and circle-mate) sees the frame; Cam (stranger) does not", rb == [{"equipped_frame_id": "profileframe:leaf"}] and rc == [{"equipped_frame_id": None}], "%s/%s" % (st, st2), "bea=%s cam=%s" % (short(rb, 60), short(rc, 60)))

# 7. Presence, then blocking -----------------------------------------------------------------------------------------------
for u in (alex, bea):
    u.rpc("set_friend_presence_sharing", {"enabled": True})
    u.rpc("publish_device_presence", {"new_status": "online", "device": "device-" + u.uid[:8]})
st, pa = alex.rpc("list_friend_presence")
st2, pb = bea.rpc("list_friend_presence")
check("before blocking: friends see each other's presence", [p["userID"] for p in pa] == [bea.uid] and [p["userID"] for p in pb] == [alex.uid], "%s/%s" % (st, st2))
st, blk = alex.insert("user_blocks", {"blocker_id": alex.uid, "blocked_id": bea.uid})
check("Alex blocks Bea", st == 201, st)
st, pa = alex.rpc("list_friend_presence")
st2, pb = bea.rpc("list_friend_presence")
check("after blocking: neither sees the other's presence", (pa, pb) == ([], []), "%s/%s" % (st, st2))
st, ra = alex.select("public_profiles?select=id&id=eq." + bea.uid)
st2, rb = bea.select("public_profiles?select=id,equipped_frame_id&id=eq." + alex.uid)
check("after blocking: neither sees the other's profile or cosmetics", (ra, rb) == ([], []), "%s/%s" % (st, st2))
st, ca = alex.rpc("list_commitment_contributions", {"challenge_ref": tog})
st2, cb = bea.rpc("list_commitment_contributions", {"challenge_ref": tog})
check("after blocking: neither sees the other's contributions", all(r["userID"] != bea.uid for r in ca) and all(r["userID"] != alex.uid for r in cb), "%s/%s" % (st, st2), "alex sees %d rows, bea sees %d rows" % (len(ca), len(cb)))
st, pa = alex.rpc("list_commitment_participants", {"challenge_ref": tog})
st2, pb = bea.rpc("list_commitment_participants", {"challenge_ref": tog})
check("after blocking: neither appears in the other's participant list", all(r["userID"] != bea.uid for r in pa) and all(r["userID"] != alex.uid for r in pb), "%s/%s" % (st, st2))
st, d = bea.insert("user_blocks", {"blocker_id": alex.uid, "blocked_id": bea.uid})
check("Bea cannot forge or read Alex's block row", st in (401, 403) and bea.select("user_blocks?select=blocker_id")[1] == [], st)
st, d = alex._call("DELETE", "/rest/v1/user_blocks?blocker_id=eq.%s&blocked_id=eq.%s" % (alex.uid, bea.uid))
check("Alex unblocks Bea (204)", st == 204, st)
st, pa = alex.rpc("list_friend_presence")
check("after unblocking: presence is visible again", [p["userID"] for p in pa] == [bea.uid], st)

# 8. Bea leaves the circle, loses access at once, rejoins, then deletes her account --------------------------------------
st, d = bea._call("DELETE", "/rest/v1/circle_members?circle_id=eq.%s&user_id=eq.%s" % (circle, bea.uid))
check("Bea leaves the circle (204)", st == 204, st)
st1, r1 = bea.select("circle_members?select=user_id&circle_id=eq." + circle)  # the circle row itself stays discoverable (request-only)
st2, r2 = bea.rpc("list_commitment_participants", {"challenge_ref": tog})
st3, r3 = bea.rpc("commitment_total", {"challenge_ref": tog})
st4, r4 = bea.rpc("circle_achievement_overview", {"for_circle": circle})
st5, r5 = bea.rpc("evaluate_circle_achievements", {"circle": circle})
st6, r6 = bea.rpc("record_commitment_contribution", {"challenge_ref": tog, "for_day": str(today), "day_value": 1, "day_completed": True})
st7, r7 = bea.rpc("list_commitment_contributions", {"challenge_ref": tog})
check("Bea loses access immediately (circle, roster, total, achievements, evaluation, contributions)",
      (r1, r2, r3, r4, r5, r6, r7) == ([], [], None, [], None, False, []), "%s/%s/%s/%s/%s/%s/%s" % (st1, st2, st3, st4, st5, st6, st7), short((r1, r2, r3, r4, r5, r6, r7), 300))
st, _ = bea.insert("circle_join_requests", {"circle_id": circle, "user_id": bea.uid})
alex.patch("circle_join_requests?circle_id=eq.%s&user_id=eq.%s" % (circle, bea.uid), {"status": "approved"})
st2, _ = bea.insert("circle_members", {"circle_id": circle, "user_id": bea.uid, "role": "member"})
check("Bea is re-admitted through a fresh request (an old approval is single use)", (st, st2) == (201, 201), "%s/%s" % (st, st2))

old_refresh = bea.refresh
old_token = bea.token
st, d = bea.rpc("delete_my_account")
check("Bea deletes her account with her own JWT (delete_my_account)", (st, d) == (200, True), st, short(d))
refresh_status, refresh_body = Session(API, KEY, "x", "x").refresh_session(old_refresh)
check("Bea's old refresh token no longer refreshes (real GoTrue)", refresh_status in (400, 401, 403), refresh_status, (refresh_body or {}).get("error_code", "") if isinstance(refresh_body, dict) else "")
st, body = bea.get_user()
check("Bea's old access token is refused by GoTrue /user", st in (401, 403, 404), st, short(body, 100))
st, body = Session(API, KEY, bea.email, PASSWORD)._call("POST", "/auth/v1/token?grant_type=password", {"email": bea.email, "password": PASSWORD}, bearer=False)
check("Bea cannot sign in again (400 invalid credentials)", st == 400, st)
st, body = bea.rpc("save_own_profile", {"descriptor": {"id": bea.uid, "handle": "ghost" + run, "displayName": "Ghost", "interests": [], "participation": "withFriends"}})
st2, gone = alex.select("profiles?select=id&id=eq." + bea.uid)
st3, gp = alex.select("public_profiles?select=id&id=eq." + bea.uid)
check("her still-valid JWT cannot recreate a profile (no auth user to hang it on)", (st >= 400 or body is False) and gone == [] and gp == [], st, short(body, 100))
st, body = bea.insert("circles", {"id": str(uuid.uuid4()), "owner_id": bea.uid, "name": "Ghost circle", "visibility": "private"})
st2, body2 = commitment(bea, str(uuid.uuid4()), "Ghost walk", "together", None, ["other"], None, 10, 1, today, today + datetime.timedelta(days=3), "amount")
st3, body3 = bea.insert("goals", {"owner_id": bea.uid, "title": "ghost", "category": "reading", "metric_kind": "completion", "target_value": 1, "cadence": "daily"})
check("her stale JWT creates nothing (circle, commitment, goal all refused: no auth user for the foreign keys)",
      st >= 400 and (st2 >= 400 or body2 is False) and st3 >= 400, "%s/%s/%s" % (st, st2, st3), "commitment=%s" % short(body2, 80))
sql_rows = sql("select count(*) from public.profiles where id = '%s'; select count(*) from auth.users where id = '%s'; select count(*) from public.commitment_contributions where user_id = '%s'; "
               "select count(*) from public.circle_members where user_id = '%s'" % ((bea.uid,) * 4)).split()
check("HARNESS recount: no profile, auth user, contribution or membership row of Bea remains", sql_rows == ["0", "0", "0", "0"], "-", " ".join(sql_rows))

# Alex stays consistent ------------------------------------------------------------------------------------------------------
st, c = alex.select("circles?select=id,owner_id&id=eq." + circle)
check("Alex still owns and reads the circle", c == [{"id": circle, "owner_id": alex.uid}], st)
st, ov = alex.rpc("circle_achievement_overview", {"for_circle": circle})
ids_after = [u["achievement_id"] for u in ov[0]["unlocks"]]
check("the circle's achievement remains after Bea's deletion", "circle-first-commitment" in ids_after, st, short(ids_after))
st, parts = alex.rpc("list_commitment_participants", {"challenge_ref": tog})
check("Alex's roster lists only Alex", [p["userID"] for p in parts] == [alex.uid], st)
st, tot = alex.rpc("commitment_total", {"challenge_ref": tog})
check("Alex's commitment total no longer includes Bea (27 = his five days with one revision)", (st, tot) == (200, 27), st, "total=%s" % tot)
st, rb = alex.select("public_profiles?select=equipped_frame_id&id=eq." + alex.uid)
check("Alex's frame and profile are unchanged", rb == [{"equipped_frame_id": "profileframe:leaf"}], st)
st, n = alex.rpc("evaluate_circle_achievements", {"circle": circle})
check("a fresh evaluation after the deletion succeeds", st == 200 and isinstance(n, int), st, "new=%s" % n)

# Summary -----------------------------------------------------------------------------------------------------------------------
failed = [r for r in RESULTS if not r[1]]
print("\n%d checks, %d passed, %d failed" % (len(RESULTS), len(RESULTS) - len(failed), len(failed)))
if MARKDOWN:
    with open(MARKDOWN, "w") as f:
        f.write("| # | Check | Result | HTTP | Detail |\n|---|---|---|---|---|\n")
        for i, (name, ok, status, detail) in enumerate(RESULTS, 1):
            f.write("| %d | %s | %s | %s | %s |\n" % (i, name.replace("|", "/"), "PASS" if ok else "FAIL", status, detail.replace("|", "/")))
sys.exit(1 if failed else 0)
