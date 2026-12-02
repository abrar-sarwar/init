#!/usr/bin/env python3
"""Shared-circle lifecycle through the SAME table and RPC calls the Swift `SupabaseCircleRepository` makes (migration 0029),
on a LOCAL Supabase CLI stack, with real GoTrue sessions for four people: Alex (owner), Bea (member), Cam (stranger) and
Dee (applicant). Requests go through Kong with the publishable key and each person's own JWT; the service role is never
used and tokens are never printed. One step no client can do is done as the database owner and labelled HARNESS: backdating
the rate-limit ledger to prove the window lifts.

usage: scripts/circles-api-check.sh <supabase-project-dir> [--markdown out.md]
Refuses any API URL that is not http://127.0.0.1:<port>."""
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
run = uuid.uuid4().hex[:6]


def short(body, n=140):
    text = json.dumps(body, default=str)
    return text if len(text) <= n else text[:n] + "..."


def check(name, ok, status, detail=""):
    RESULTS.append((name, bool(ok), status, detail))
    print(("PASS  " if ok else "FAIL  ") + name + "  [HTTP %s]  %s" % (status, detail))


def message(body):
    return body.get("message") if isinstance(body, dict) else body


def db_container():
    env = subprocess.run(["supabase", "status", "-o", "env"], cwd=PROJECT, capture_output=True, text=True).stdout
    port = re.search(r'^DB_URL="?postgresql://[^:]+:[^@]+@127\.0\.0\.1:(\d+)/', env, re.M).group(1)
    names = subprocess.run(["docker", "ps", "--format", "{{.Names}} {{.Ports}}"], capture_output=True, text=True).stdout
    for line in names.splitlines():
        if ":%s->5432" % port in line:
            return line.split()[0]
    raise SystemExit("no db container for port " + port)


def harness_sql(statement):
    out = subprocess.run(["docker", "exec", "-i", db_container(), "psql", "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1", "-U", "supabase_admin", "-d", "postgres"],
                         input=statement, capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit("harness sql failed: " + out.stderr[:300])
    return out.stdout.strip()


def account(label):
    s = Session(API, KEY, "%s-%s@verify.local" % (label, run), PASSWORD)
    status = s.sign_up()
    st, _ = s.rpc("save_own_profile", {"descriptor": {"id": s.uid, "handle": "%s%s" % (label, run), "displayName": label.title(), "interests": [],
                                                       "participation": "withFriends", "onboardingCompletedAt": "2026-12-01T00:00:00Z", "showsMiloToOthers": True}})
    return s, status, st


def new_circle(owner, visibility, name, limit=None):
    cid = str(uuid.uuid4())
    row = {"id": cid, "owner_id": owner.uid, "name": "%s %s" % (name, run), "visibility": visibility, "focus_categories": ["education"]}
    if limit:
        row["member_limit"] = limit
    st, body = owner.insert("circles", row)
    return cid, st, body


def code_of(user, cid):
    st, body = user.select("circle_invites?select=code&circle_id=eq." + cid)
    return (body[0]["code"] if st == 200 and body else None), st


# 1. Accounts ---------------------------------------------------------------------------------------------------------
alex, s1, p1 = account("alex")
bea, s2, p2 = account("bea")
cam, s3, p3 = account("cam")
dee, s4, p4 = account("dee")
check("sign up / sign in Alex, Bea, Cam, Dee with profiles (real GoTrue)", all(x == 200 for x in (s1, s2, s3, s4, p1, p2, p3, p4)), "%s/%s/%s/%s" % (s1, s2, s3, s4))

# 2. Alex creates; the owner row and the code exist at once ------------------------------------------------------------
crew, st, _ = new_circle(alex, "invite_only", "Crew", limit=4)
check("Alex creates an invite-only circle (the same table insert the app makes)", st == 201, st)
st, mem = alex.select("circle_members?select=user_id,role&circle_id=eq." + crew)
check("the creator is the owner member, created atomically by the database", mem == [{"user_id": alex.uid, "role": "owner"}], st, short(mem))
alex_code, st = code_of(alex, crew)
check("Alex reads his invite code right after creating (10 characters, no 0/O/1/I)", bool(alex_code) and re.fullmatch(r"[A-HJ-NP-Z2-9]{10}", alex_code) is not None, st, "code length %s" % (len(alex_code) if alex_code else None))
st, cards = alex.rpc("my_circles")
check("my_circles returns the circle with Alex as owner and no code field", st == 200 and len(cards) == 1 and cards[0]["my_role"] == "owner" and not any("code" in k or "invite" in k for k in cards[0]), st, short(sorted(cards[0].keys()) if cards else cards, 200))

# 3. Cam, the stranger, learns nothing -------------------------------------------------------------------------------
st1, c1 = cam.select("circle_invites?select=code&circle_id=eq." + crew)
st2, c2 = cam.select("circle_members?select=user_id&circle_id=eq." + crew)
st3, c3 = cam.rpc("circle_members_public", {"target_circle_id": crew})
st4, c4 = cam.rpc("circle_detail", {"target_circle_id": crew})
st5, c5 = cam.select("circles?select=id&id=eq." + crew)
check("Cam cannot read the code, the members, the member list, the detail or the row of an invite-only circle", (c1, c2, c3, c4, c5) == ([], [], [], [], []), "%s/%s/%s/%s/%s" % (st1, st2, st3, st4, st5))
st, body = cam.insert("circle_members", {"circle_id": crew, "user_id": cam.uid, "role": "member"})
check("Cam cannot add himself to the circle by inserting a membership row (403 RLS)", st in (401, 403), st, short(message(body), 90))
st, body = cam.insert("circle_invites", {"circle_id": crew, "code": "AAAAAAAAAA"})
check("nobody can write a code through the table (403)", st in (401, 403), st)

# 3b. Anonymous callers --------------------------------------------------------------------------------------------------
st, body = Session(API, KEY, "x", "x")._call("POST", "/rest/v1/rpc/redeem_circle_invite", {"invite_code": alex_code}, bearer=False)
check("an anonymous caller (publishable key, no sign-in) cannot redeem (401/403)", st in (401, 403), st, short(message(body), 80))

# 4. Bea redeems ----------------------------------------------------------------------------------------------------------
st, got = bea.rpc("redeem_circle_invite", {"invite_code": alex_code.lower()[:5] + " - " + alex_code[5:]})
check("Bea redeems the code (any case, spaces, hyphen) and gets the circle id", (st, got) == (200, crew), st, short(got))
st, again = bea.rpc("redeem_circle_invite", {"invite_code": alex_code})
st2, mem = alex.select("circle_members?select=user_id&circle_id=eq." + crew)
check("redeeming again succeeds and adds nobody (idempotent)", (st, again, len(mem)) == (200, crew, 2), "%s/%s" % (st, st2))
st, people = alex.rpc("circle_members_public", {"target_circle_id": crew})
bea_row = next((p for p in people if p["user_id"] == bea.uid), None)
check("Bea appears in Alex's member list WITH her public profile", st == 200 and bea_row and bea_row["handle"] == "bea" + run and bea_row["display_name"] == "Bea" and bea_row["member_role"] == "member", st, short(bea_row))
bcode, st = code_of(bea, crew)
st2, bdetail = bea.rpc("circle_detail", {"target_circle_id": crew})
check("Bea, a member, reads the code and the detail (role member, 2 members)", bcode == alex_code and bdetail and bdetail[0]["my_role"] == "member" and bdetail[0]["member_count"] == 2, "%s/%s" % (st, st2))

# 5. Uniform failures ----------------------------------------------------------------------------------------------------
priv, _, _ = new_circle(alex, "private", "Private")
ask, _, _ = new_circle(alex, "request_only", "Ask")
priv_code = harness_sql("select code from public.circle_invites where circle_id = '%s'" % priv)
ask_code = harness_sql("select code from public.circle_invites where circle_id = '%s'" % ask)
res = [cam.rpc("redeem_circle_invite", {"invite_code": c}) for c in ("ZZZZZZZZZZ", priv_code, ask_code, "")]
check("an unknown code, a private circle's code, a request-only circle's code and an empty code all fail identically (200 null)", all(r == (200, None) for r in res), "/".join(str(r[0]) for r in res), short([r[1] for r in res]))
check("HARNESS: those codes are real (the test knows them as the database owner), so the refusal is the rule, not a typo", len(priv_code) == 10 and len(ask_code) == 10, "-")

# 6. Member limit and blocks ---------------------------------------------------------------------------------------------------
tiny, _, _ = new_circle(alex, "invite_only", "Tiny", limit=2)
tiny_code, _ = code_of(alex, tiny)
st1, r1 = bea.rpc("redeem_circle_invite", {"invite_code": tiny_code})
st2, r2 = cam.rpc("redeem_circle_invite", {"invite_code": tiny_code})
st3, mem = alex.select("circle_members?select=user_id&circle_id=eq." + tiny)
check("the member limit holds: the second seat is taken, the third redeem fails like a wrong code", (r1, r2, len(mem)) == (tiny, None, 2), "%s/%s" % (st1, st2))
st, body = alex.patch("circles?id=eq." + tiny, {"member_limit": 1})
check("a limit below the current members is refused (400 limit_below_members)", st == 400 and message(body) == "limit_below_members", st, short(message(body)))
open_c, _, _ = new_circle(alex, "public", "Open", limit=2)
st1, _ = bea.rpc("join_public_circle", {"target_circle_id": open_c})
st2, body = cam.rpc("join_public_circle", {"target_circle_id": open_c})
check("joining an open circle works once; when full the next join is refused (400 circle_full)", st1 == 204 and st2 == 400 and message(body) == "circle_full", "%s/%s" % (st1, st2))

st, _ = alex.insert("user_blocks", {"blocker_id": alex.uid, "blocked_id": dee.uid})
st1, r1 = dee.rpc("redeem_circle_invite", {"invite_code": alex_code})
st2, r2 = dee.rpc("circle_detail", {"target_circle_id": open_c})
st3, r3 = dee.rpc("discoverable_circles")
st4, r4 = dee.rpc("join_public_circle", {"target_circle_id": open_c})
check("a person Alex blocked cannot redeem, see an open circle's detail or its discovery card, or join it", (r1, r2) == (None, []) and not [c for c in r3 if c["owner_id"] == alex.uid] and st4 == 403, "%s/%s/%s/%s" % (st1, st2, st3, st4))
alex._call("DELETE", "/rest/v1/user_blocks?blocker_id=eq.%s&blocked_id=eq.%s" % (alex.uid, dee.uid))

# 7. Request-only flow -----------------------------------------------------------------------------------------------------------
st1, _ = dee.rpc("request_to_join_circle", {"target_circle_id": ask})
st2, _ = dee.rpc("request_to_join_circle", {"target_circle_id": ask})
st3, pend = alex.rpc("pending_circle_requests", {"target_circle_id": ask})
st4, pend_dee = dee.rpc("pending_circle_requests", {"target_circle_id": ask})
st5, body = dee.rpc("resolve_circle_request", {"target_circle_id": ask, "applicant": dee.uid, "approve": True})
check("Dee requests twice (idempotent); only Alex lists the request, with her profile; Dee cannot approve herself (403)", (st1, st2, st4, st5) == (204, 204, 200, 403) and [p["user_id"] for p in pend] == [dee.uid] and pend[0]["handle"] == "dee" + run and pend_dee == [], "%s/%s/%s/%s/%s" % (st1, st2, st3, st4, st5))
st1, _ = alex.rpc("resolve_circle_request", {"target_circle_id": ask, "applicant": dee.uid, "approve": True})
st2, role = alex.select("circle_members?select=role&circle_id=eq.%s&user_id=eq.%s" % (ask, dee.uid))
st3, body = alex.rpc("resolve_circle_request", {"target_circle_id": ask, "applicant": dee.uid, "approve": True})
check("Alex approves: Dee is a member; approving again says no_such_request (400)", st1 == 204 and role == [{"role": "member"}] and st3 == 400 and message(body) == "no_such_request", "%s/%s/%s" % (st1, st2, st3))

# 8. Roles, removal, leaving, transfer -------------------------------------------------------------------------------------------------
st, body = alex.patch("circle_members?circle_id=eq.%s&user_id=eq.%s" % (crew, bea.uid), {"role": "admin"})
st1, body1 = bea.rpc("remove_circle_member", {"target_circle_id": crew, "member": alex.uid})
check("Bea (admin) cannot remove the owner (403 not_allowed)", st == 200 and st1 == 403 and message(body1) == "not_allowed", "%s/%s" % (st, st1), short(message(body1)))
st, body = alex.rpc("leave_circle", {"target_circle_id": crew})
check("the owner cannot leave without transferring (400 owner_cannot_leave)", st == 400 and message(body) == "owner_cannot_leave", st)
st1, _ = alex.rpc("redeem_circle_invite", {"invite_code": "AAAAAAAAAA"})
tiny2, _, _ = new_circle(alex, "invite_only", "Roles")
t2code, _ = code_of(alex, tiny2)
for u in (bea, cam):
    u.rpc("redeem_circle_invite", {"invite_code": t2code})
st1, body1 = cam.rpc("remove_circle_member", {"target_circle_id": tiny2, "member": bea.uid})
st2, _ = alex.rpc("remove_circle_member", {"target_circle_id": tiny2, "member": cam.uid})
st3, mem = alex.select("circle_members?select=user_id&circle_id=eq." + tiny2)
check("a plain member cannot remove anyone (403); Alex removes Cam (204) and Cam is gone from the circle", (st1, st2, sorted(m["user_id"] for m in mem)) == (403, 204, sorted([alex.uid, bea.uid])), "%s/%s/%s" % (st1, st2, st3))
st, _ = bea.rpc("leave_circle", {"target_circle_id": crew})
st2, mem = alex.select("circle_members?select=user_id&circle_id=eq." + crew)
st3, bea_circles = bea.rpc("my_circles")
check("Bea leaves (204) and immediately loses the circle, its code and its members", st == 204 and [m["user_id"] for m in mem] == [alex.uid] and crew not in [c["id"] for c in bea_circles] and code_of(bea, crew)[0] is None, "%s/%s/%s" % (st, st2, st3))
st, body = alex.rpc("transfer_circle_ownership", {"target_circle_id": tiny2, "new_owner": bea.uid})
st2, body2 = alex.rpc("leave_circle", {"target_circle_id": tiny2})
st3, owner = bea.select("circles?select=owner_id&id=eq." + tiny2)
check("Alex transfers ownership to Bea (204) and can then leave (204)", (st, st2, owner) == (204, 204, [{"owner_id": bea.uid}]), "%s/%s/%s" % (st, st2, st3))

# 9. Regeneration and discovery -----------------------------------------------------------------------------------------------------------
fresh_circle, _, _ = new_circle(alex, "invite_only", "Rotate")
old, _ = code_of(alex, fresh_circle)
st1, newcode = cam.rpc("regenerate_circle_invite", {"target_circle_id": fresh_circle})
st2, newcode = alex.rpc("regenerate_circle_invite", {"target_circle_id": fresh_circle})
st3, r_old = cam.rpc("redeem_circle_invite", {"invite_code": old})
st4, r_new = cam.rpc("redeem_circle_invite", {"invite_code": newcode})
check("only an admin regenerates a code (403 for Cam); the old code stops working and the new one works", (st1, st2, r_old, r_new) == (403, 200, None, fresh_circle) and newcode != old, "%s/%s/%s/%s" % (st1, st2, st3, st4))
st, found = dee.rpc("discoverable_circles")
names = {c["name"] for c in found}
check("discovery lists the open and request-only circles, never the private or invite-only ones, and no card carries a code", st == 200 and ("Open " + run) in names and ("Ask " + run) in names and ("Private " + run) not in names and ("Crew " + run) not in names and not any(("code" in k or "invite" in k) for c in found for k in c), st, "%d cards" % len(found))
st, detail = cam.rpc("circle_detail", {"target_circle_id": ask})
st2, hidden = cam.rpc("circle_detail", {"target_circle_id": priv})
check("a discoverable circle has a detail card for strangers; a private one has none", st == 200 and len(detail) == 1 and detail[0]["my_role"] is None and hidden == [], "%s/%s" % (st, st2))

# 10. Adoption of a device-local circle ------------------------------------------------------------------------------------------------------
local_id = str(uuid.uuid4())
args = {"circle_id": local_id, "circle_name": "From my phone " + run, "circle_visibility": "invite_only", "circle_tagline": None, "circle_about": None, "circle_rules": None,
        "circle_member_limit": 6, "circle_categories": ["reading"], "circle_theme_id": None, "circle_leaderboard": None, "circle_created_at": "2026-11-01T10:00:00Z"}
st1, r1 = bea.rpc("adopt_local_circle", args)
st2, r2 = bea.rpc("adopt_local_circle", args)
st3, r3 = cam.rpc("adopt_local_circle", args)
st4, own = bea.select("circle_members?select=role&circle_id=eq." + local_id)
check("adopting a device-local circle creates it under its own id with the caller as owner; again says exists; another account is refused (403)", (r1, r2, st3, own) == ("created", "exists", 403, [{"role": "owner"}]), "%s/%s/%s/%s" % (st1, st2, st3, st4))

# 11. Rate limit ----------------------------------------------------------------------------------------------------------------------------------
eve, *_ = account("eve")
codes = [eve.rpc("redeem_circle_invite", {"invite_code": "ABCDEFGHJK"}) for _ in range(9)]
st_valid, r_valid = eve.rpc("redeem_circle_invite", {"invite_code": old if False else newcode})
check("the ninth wrong guess in ten minutes is refused (400 rate_limited), even for a valid code", all(c == (200, None) for c in codes[:8]) and codes[8][0] == 400 and message(codes[8][1]) == "rate_limited" and st_valid == 400, "%s...%s/%s" % (codes[0][0], codes[8][0], st_valid))
harness_sql("update public.circle_invite_attempts set attempted_at = now() - interval '11 minutes' where user_id = '%s'" % eve.uid)
st, r = eve.rpc("redeem_circle_invite", {"invite_code": newcode})
check("HARNESS backdated the ledger 11 minutes: the limit lifts and the valid code works", (st, r) == (200, fresh_circle), st)

# Summary -------------------------------------------------------------------------------------------------------------------------------------------------
failed = [r for r in RESULTS if not r[1]]
print("\n%d checks, %d passed, %d failed" % (len(RESULTS), len(RESULTS) - len(failed), len(failed)))
if MARKDOWN:
    with open(MARKDOWN, "w") as f:
        f.write("| # | Check | Result | HTTP | Detail |\n|---|---|---|---|---|\n")
        for i, (name, ok, status, detail) in enumerate(RESULTS, 1):
            f.write("| %d | %s | %s | %s | %s |\n" % (i, name.replace("|", "/"), "PASS" if ok else "FAIL", status, detail.replace("|", "/")))
sys.exit(1 if failed else 0)
