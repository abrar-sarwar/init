"""Tiny client for a LOCAL Supabase CLI stack: real GoTrue sessions, PostgREST through Kong, publishable
key only. Used by scripts/two_account_api_check.py. Refuses anything that is not http://127.0.0.1:<port>.
Tokens are held in memory and never printed."""
import json
import re
import subprocess
import urllib.error
import urllib.request


def local_stack(project_dir):
    out = subprocess.run(["supabase", "status", "-o", "env"], cwd=project_dir, capture_output=True, text=True).stdout

    def pick(name):
        m = re.search(r'^%s="?([^"\n]*)"?$' % name, out, re.M)
        return m.group(1) if m else ""

    api, key = pick("API_URL"), pick("PUBLISHABLE_KEY")
    if not re.match(r"^http://127\.0\.0\.1:\d+$", api):
        raise SystemExit("refusing: %s is not a local stack" % api)
    if not key.startswith("sb_publishable_"):
        raise SystemExit("refusing: expected a publishable key")
    return api, key


class Session:
    def __init__(self, api, key, email, password):
        self.api, self.key, self.email, self.password = api, key, email, password
        self.token = self.refresh = self.uid = None

    def _call(self, method, path, body=None, headers=None, bearer=True):
        h = {"apikey": self.key, "Content-Type": "application/json"}
        if bearer:
            h["Authorization"] = "Bearer " + (self.token or self.key)
        h.update(headers or {})
        req = urllib.request.Request(self.api + path, method=method, headers=h,
                                     data=None if body is None else json.dumps(body).encode())
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read().decode()
                return r.status, (json.loads(raw) if raw else None)
        except urllib.error.HTTPError as e:
            raw = e.read().decode()
            try:
                return e.code, json.loads(raw)
            except ValueError:
                return e.code, raw

    def sign_up(self):
        s, b = self._call("POST", "/auth/v1/signup", {"email": self.email, "password": self.password}, bearer=False)
        if s != 200 or "access_token" not in (b or {}):
            s, b = self._call("POST", "/auth/v1/token?grant_type=password",
                              {"email": self.email, "password": self.password}, bearer=False)
        if s == 200:
            self.token, self.refresh, self.uid = b["access_token"], b["refresh_token"], b["user"]["id"]
        return s

    def refresh_session(self, old_refresh=None):
        s, b = self._call("POST", "/auth/v1/token?grant_type=refresh_token",
                          {"refresh_token": old_refresh or self.refresh}, bearer=False)
        if s == 200:
            self.token, self.refresh = b["access_token"], b["refresh_token"]
        return s, b

    def rpc(self, fn, args=None):
        return self._call("POST", "/rest/v1/rpc/" + fn, args or {})

    def select(self, table_query):
        return self._call("GET", "/rest/v1/" + table_query)

    def insert(self, table, row):
        return self._call("POST", "/rest/v1/" + table, row, {"Prefer": "return=representation"})

    def patch(self, table_query, row):
        return self._call("PATCH", "/rest/v1/" + table_query, row, {"Prefer": "return=representation"})

    def get_user(self):
        return self._call("GET", "/auth/v1/user")
