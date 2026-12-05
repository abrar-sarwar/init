#!/usr/bin/env python3
"""Friends-beta checks against the HOSTED Supabase project, through the public API only.

Creates three throwaway accounts (Alex, Bea, Cam), exercises what the beta relies on with each user's own JWT and the
publishable/anon key, then deletes the three accounts with delete_my_account (which is itself checked). Never uses a
service-role key: it refuses one. Tokens and keys are never printed.

Covers: migrations 0041 (owner-only goal documents), 0042 (circle consent), 0043 (feedback, diagnostics, screenshot
bucket), plus the social path (friends, circle join by request, shared commitment, leaving) and account deletion.

usage: scripts/hosted_beta_check.py [--xcconfig Config/Secrets.Development.xcconfig] [--markdown out.md] [--keep]
  --keep  leave the accounts in place (they are named beta-check-*); default deletes them."""
import base64
import datetime
import json
import os
import re
import sys
import urllib.error
import urllib.request
import uuid

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stack_client import Session  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ARGS = sys.argv[1:]
XC = ARGS[ARGS.index("--xcconfig") + 1] if "--xcconfig" in ARGS else os.path.join(ROOT, "Config/Secrets.Development.xcconfig")
MARKDOWN = ARGS[ARGS.index("--markdown") + 1] if "--markdown" in ARGS else None
KEEP = "--keep" in ARGS


def hosted_config(path):
    text = open(path).read()

    def pick(name):
        m = re.search(r"^\s*%s\s*=\s*(.+?)\s*$" % name, text, re.M)
        return m.group(1).replace("$()", "") if m else ""

    url, key = pick("SUPABASE_URL"), pick("SUPABASE_ANON_KEY")
    if not re.match(r"^https://[a-z0-9]+\.supabase\.co/?$", url):
        raise SystemExit("refusing: SUPABASE_URL is not a hosted https://<ref>.supabase.co project")
    if key.startswith("sb_secret_"):
        raise SystemExit("refusing: that is a secret key")
    if key.count(".") == 2:
        payload = key.split(".")[1]
        claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        if claims.get("role") != "anon":
            raise SystemExit("refusing: the key's role is not anon")
    elif not key.startswith("sb_publishable_"):
        raise SystemExit("refusing: unrecognised key type")
    return url.rstrip("/"), key


API, KEY = hosted_config(XC)
RUN = uuid.uuid4().hex[:8]
PASSWORD = "Beta-check-" + uuid.uuid4().hex[:12]
RESULTS = []
TODAY = datetime.date.today()


def short(body, n=140):
    text = json.dumps(body, default=str)
    return text if len(text) <= n else text[:n] + "..."


def check(name, ok, status, detail=""):
    RESULTS.append((name, bool(ok), status, detail))
    print(("PASS  " if ok else "FAIL  ") + name + "  [HTTP %s]  %s" % (status, detail), flush=True)


def account(label):
    s = Session(API, KEY, "beta-check-%s-%s@example.com" % (label, RUN), PASSWORD)
    status = s.sign_up()
    st = None
    if s.uid:
        st, _ = s.rpc("save_own_profile", {"descriptor": {
            "id": s.uid, "handle": "bc%s%s" % (label[:3], RUN), "displayName": label.title() + " (beta check)",
            "interests": ["education"], "participation": "withFriends",
            "onboardingCompletedAt": "2026-12-01T00:00:00Z", "showsMiloToOthers": True}})
    return s, status, st


def storage_upload(s, bucket, path, data, content_type="image/jpeg"):
    req = urllib.request.Request(
        "%s/storage/v1/object/%s/%s" % (API, bucket, path), method="POST", data=data,
        headers={"apikey": KEY, "Authorization": "Bearer " + (s.token or KEY), "Content-Type": content_type})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()[:200]


def storage_get(s, bucket, path):
    req = urllib.request.Request("%s/storage/v1/object/authenticated/%s/%s" % (API, bucket, path),
                                 headers={"apikey": KEY, "Authorization": "Bearer " + (s.token or KEY)})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


def goal_payload(goal_id, title):
    return json.dumps({"id": goal_id, "title": title, "note": "synthetic beta check"}, sort_keys=True)


accounts = []
try:
    # 1. Accounts ----------------------------------------------------------------------------------------------------
    alex, s1, p1 = account("alex")
    bea, s2, p2 = account("bea")
    cam, s3, p3 = account("cam")
    accounts = [a for a in (alex, bea, cam) if a.uid]
    check("three new accounts sign up and get a session (email auto-confirm state decides this)",
          all(a.uid for a in (alex, bea, cam)), "%s/%s/%s" % (s1, s2, s3))
    if len(accounts) < 3:
        raise SystemExit("cannot continue without three sessions (is email confirmation on? then sign-up returns no session)")
    check("each saves a profile (save_own_profile)", (p1, p2, p3) == (200, 200, 200), "%s/%s/%s" % (p1, p2, p3))

    # 2. Personal goal documents (0041) ------------------------------------------------------------------------------
    gid, eid = str(uuid.uuid4()), str(uuid.uuid4())
    goal = {"owner_id": alex.uid, "goal_id": gid, "payload": goal_payload(gid, "Read 20 pages"), "deleted": False}
    st, _ = alex._call("POST", "/rest/v1/personal_goal_documents?on_conflict=owner_id,goal_id", [goal],
                       {"Prefer": "resolution=merge-duplicates,return=minimal"})
    check("0041 Alex upserts a goal document", st == 201, st)
    st, _ = alex._call("POST", "/rest/v1/personal_goal_documents?on_conflict=owner_id,goal_id", [goal],
                       {"Prefer": "resolution=merge-duplicates,return=minimal"})
    st2, rows = alex.select("personal_goal_documents?select=goal_id&owner_id=eq." + alex.uid)
    check("0041 the same upsert again is idempotent (still one row)", st in (200, 201) and len(rows) == 1, "%s/%s" % (st, st2))
    st, rows = bea.select("personal_goal_documents?select=goal_id&goal_id=eq." + gid)
    check("0041 Bea cannot read Alex's goal", st == 200 and rows == [], st, short(rows))
    st, rows = bea.patch("personal_goal_documents?goal_id=eq." + gid, {"payload": goal_payload(gid, "hacked")})
    check("0041 Bea cannot modify Alex's goal (0 rows)", st == 200 and rows == [], st, short(rows))
    st, body = bea._call("POST", "/rest/v1/personal_goal_documents", [{"owner_id": alex.uid, "goal_id": str(uuid.uuid4()), "payload": "{}"}])
    check("0041 Bea cannot write a goal into Alex's account", st in (401, 403), st, short(body, 80))
    st, body = Session(API, KEY, "", "")._call("GET", "/rest/v1/personal_goal_documents?select=goal_id")
    check("0041 signed-out (anon) cannot read goal documents", st in (401, 403) or body == [], st, short(body, 80))
    st, _ = alex._call("DELETE", "/rest/v1/personal_goal_documents?goal_id=eq." + gid)
    st2, rows = alex.select("personal_goal_documents?select=goal_id&goal_id=eq." + gid)
    check("0041 no hard delete, even for the owner (deletions are tombstones)", st in (401, 403) and len(rows) == 1, "%s/%s" % (st, st2))
    st, rows = alex.patch("personal_goal_documents?goal_id=eq." + gid, {"deleted": True})
    check("0041 the owner marks the goal deleted (tombstone)", st == 200 and len(rows) == 1 and rows[0]["deleted"], st)
    entry = {"owner_id": alex.uid, "entry_id": eid, "goal_id": gid,
             "payload": json.dumps({"id": eid, "source": {"manual": {}}, "value": 20}), "deleted": False}
    st, _ = alex._call("POST", "/rest/v1/personal_progress_documents", [entry], {"Prefer": "return=minimal"})
    check("0041 Alex stores a manual check-in", st == 201, st)
    health = dict(entry, entry_id=str(uuid.uuid4()), payload=json.dumps({"id": "x", "source": {"healthKit": {}}, "value": 9000}))
    st, body = alex._call("POST", "/rest/v1/personal_progress_documents", [health], {"Prefer": "return=minimal"})
    check("0041 a HealthKit reading is refused by the server (check constraint)", st == 400, st, short(body, 90))
    st, rows = cam.select("personal_progress_documents?select=entry_id")
    check("0041 Cam sees no one's check-ins", st == 200 and rows == [], st)

    # 3. Feedback and diagnostics (0043) -----------------------------------------------------------------------------
    fid = str(uuid.uuid4())
    shot = "%s/%s.jpg" % (alex.uid, fid)
    st, body = storage_upload(alex, "beta-feedback", shot, b"\xff\xd8\xff\xe0beta-check\xff\xd9")
    check("0043 Alex uploads a screenshot into his own folder", st == 200, st, short(body, 80))
    st, body = storage_upload(alex, "beta-feedback", shot, b"\xff\xd8\xff\xe0again\xff\xd9")
    check("0043 re-uploading the same screenshot is refused as a duplicate (the app treats that as sent)", st in (400, 409), st, short(body, 80))
    st, body = storage_upload(alex, "beta-feedback", "%s/x.jpg" % bea.uid, b"\xff\xd8\xff\xd9")
    check("0043 Alex cannot upload into Bea's folder", st in (400, 403), st, short(body, 80))
    check("0043 nobody reads screenshots through the API, the sender included", storage_get(alex, "beta-feedback", shot) in (400, 403, 404), "-")
    fb = {"id": fid, "user_id": alex.uid, "kind": "bug", "message": "beta check: synthetic feedback, ignore",
          "app_version": "0.1.0", "build": "check", "os_version": "script", "device_model": "script", "screenshot_path": shot}
    st, body = alex._call("POST", "/rest/v1/beta_feedback", fb, {"Prefer": "return=minimal"})
    check("0043 Alex sends feedback", st == 201, st, short(body, 80))
    st, body = alex._call("POST", "/rest/v1/beta_feedback", fb, {"Prefer": "return=minimal"})
    check("0043 a retried send is refused as a duplicate (23505), never stored twice", st == 409 and "23505" in json.dumps(body), st)
    st, body = alex.select("beta_feedback?select=id")
    check("0043 the sender cannot read feedback back", st in (401, 403), st, short(body, 80))
    st, body = bea._call("POST", "/rest/v1/beta_feedback", dict(fb, id=str(uuid.uuid4()), screenshot_path=None), {"Prefer": "return=minimal"})
    check("0043 Bea cannot send feedback as Alex", st in (401, 403), st)
    diag = {"id": str(uuid.uuid4()), "user_id": cam.uid, "kind": "error", "area": "beta-check", "detail": "synthetic",
            "app_version": "0.1.0", "build": "check", "os_version": "script", "device_model": "script",
            "occurred_at": datetime.datetime.now(datetime.timezone.utc).isoformat()}
    st, body = cam._call("POST", "/rest/v1/beta_diagnostics", diag, {"Prefer": "return=minimal"})
    check("0043 Cam's app sends a diagnostic report", st == 201, st, short(body, 80))
    st, body = Session(API, KEY, "", "")._call("POST", "/rest/v1/beta_diagnostics", dict(diag, id=str(uuid.uuid4())), {"Prefer": "return=minimal"})
    check("0043 signed-out clients cannot send diagnostics", st in (401, 403), st)

    # 4. Social: friends, circle by request, consent (0042), shared commitment, leaving --------------------------------
    st1, r1 = alex.rpc("change_friendship", {"other": bea.uid, "action": "request"})
    st2, r2 = bea.rpc("change_friendship", {"other": alex.uid, "action": "accept"})
    check("Alex and Bea become friends (request, accept)", (st1, st2, r1, r2) == (200, 200, True, True), "%s/%s" % (st1, st2))
    circle = str(uuid.uuid4())
    st, _ = alex.insert("circles", {"id": circle, "owner_id": alex.uid, "name": "Beta check " + RUN,
                                     "visibility": "request_only", "focus_categories": ["education"]})
    check("Alex creates a request-only circle", st == 201, st)
    st, body = alex.insert("circle_members", {"circle_id": circle, "user_id": cam.uid, "role": "member"})
    check("0042 the owner cannot add Cam without Cam's consent", st in (401, 403), st, short(body, 80))
    st, _ = bea.insert("circle_members", {"circle_id": circle, "user_id": bea.uid, "role": "member"})
    check("0042 Bea cannot join without an approved request", st in (401, 403), st)
    st_req, _ = bea.insert("circle_join_requests", {"circle_id": circle, "user_id": bea.uid})
    st_ok, rows = alex.patch("circle_join_requests?circle_id=eq.%s&user_id=eq.%s" % (circle, bea.uid), {"status": "approved"})
    st, _ = bea.insert("circle_members", {"circle_id": circle, "user_id": bea.uid, "role": "member"})
    check("Bea requests, Alex approves, Bea joins", (st_req, st_ok, len(rows or []), st) == (201, 200, 1, 201), "%s/%s/%s" % (st_req, st_ok, st))
    st, mem = cam.select("circle_members?select=user_id&circle_id=eq." + circle)
    check("Cam (not a member) sees none of the circle's members", st == 200 and mem == [], st, short(mem))

    tog = str(uuid.uuid4())
    st, body = alex.rpc("create_group_commitment", {
        "commitment_id": tog, "commitment_title": "Read together", "commitment_detail": "", "commitment_mode": "together",
        "metric_source": None, "metric_tags": [], "metric_categories": ["education"], "commitment_circle": circle,
        "shared_target": 100, "period": "overall", "daily": 10, "rest_days": 1, "first_day": str(TODAY - datetime.timedelta(days=2)),
        "last_day": str(TODAY + datetime.timedelta(days=20)), "member_zone": "UTC", "member_sharing": "amount",
        "member_consent": False, "member_target": None})
    check("Alex creates a shared commitment in the circle", (st, body) == (200, True), st, short(body))
    st, inv = bea.rpc("list_my_commitment_invitations")
    st2, joined = bea.rpc("join_group_commitment", {"challenge_ref": tog, "member_zone": "UTC", "member_sharing": "amount",
                                                     "member_consent": False, "member_target": None})
    check("Bea sees the invitation and accepts", st == 200 and any(i["id"] == tog for i in inv) and joined is True, "%s/%s" % (st, st2))
    st, ok = bea.rpc("record_commitment_contribution", {"challenge_ref": tog, "for_day": str(TODAY), "day_value": 12, "day_completed": True})
    st2, rows = alex.rpc("list_commitment_contributions", {"challenge_ref": tog})
    seen = [r for r in (rows or []) if r.get("userID") == bea.uid]
    check("Bea checks in; Alex sees Bea's progress from his account", ok is True and len(seen) == 1 and seen[0]["value"] == 12, "%s/%s" % (st, st2), short(seen))
    st, rows = cam.rpc("list_commitment_contributions", {"challenge_ref": tog})
    st2, joined = cam.rpc("join_group_commitment", {"challenge_ref": tog, "member_zone": "UTC", "member_sharing": "amount",
                                                     "member_consent": False, "member_target": None})
    check("Cam (third account) can neither read nor join the commitment", rows == [] and joined is False, "%s/%s" % (st, st2))
    st, _ = bea.rpc("leave_circle", {"target_circle_id": circle})
    st2, mem = bea.select("circle_members?select=user_id&circle_id=eq." + circle)
    check("Bea leaves the circle and immediately loses its member list", st == 204 and mem == [], "%s/%s" % (st, st2), short(mem))

    # 5. Discovery by email needs a proven address (0045) ----------------------------------------------------------
    st, _ = cam.rpc("set_discovery_settings", {"email_on": True, "phone_on": False})
    st2, mine = cam.rpc("my_discovery_settings")
    check("0045 an email/password account is told its email can't be used for discovery",
          st == 200 and isinstance(mine, list) and mine and mine[0]["emailVerified"] is False, "%s/%s" % (st, st2), short(mine))
    st, found = alex.rpc("match_contacts", {"emails": [cam.email], "phones": None})
    check("0045 an auto-confirmed (unproven) address is not matched, even when it opted in", st == 200 and found == [], st, short(found))

    # 6. Session refresh ---------------------------------------------------------------------------------------------
    old = cam.refresh
    st, _ = cam.refresh_session()
    st2, _ = cam.refresh_session(old)
    st3, me = cam.get_user()
    check("a refresh token rotates; the new session works", st == 200 and st3 == 200 and me.get("id") == cam.uid, "%s/%s/%s" % (st, st2, st3),
          "reusing the old token: HTTP %s" % st2)
finally:
    # 7. Account deletion (and cleanup) ------------------------------------------------------------------------------
    if not KEEP:
        for a in accounts:
            st, done = a.rpc("delete_my_account")
            st2, me = a.get_user()
            check("%s deletes the account with their own session; the session stops working" % a.email.split("-")[2].title(),
                  (st, done) == (200, True) and st2 in (401, 403, 404), "%s/%s" % (st, st2))

passed = sum(1 for r in RESULTS if r[1])
print("\n%d/%d passed against %s (accounts %s)" % (passed, len(RESULTS), API.split("//")[1].split(".")[0], "kept" if KEEP else "deleted"))
if MARKDOWN:
    with open(MARKDOWN, "w") as f:
        f.write("| Check | Result | HTTP | Detail |\n|---|---|---|---|\n")
        for name, ok, st, detail in RESULTS:
            f.write("| %s | %s | %s | %s |\n" % (name, "PASS" if ok else "FAIL", st, str(detail).replace("|", "/")))
sys.exit(0 if passed == len(RESULTS) else 1)
