# Context engine

Two layers decide what a model sees. Both are allowlists: anything not named is dropped.

## Device: `AIContextBuilder` (InItCore)

| Field | milo.chat | milo.daily_checkin | goals.generate |
|---|---|---|---|
| First name (from display name, ≤30 chars) | ✓ | ✓ | ✓ |
| Local date and hour | ✓ | ✓ | |
| Accountability style | ✓ | ✓ | ✓ |
| Interests (category names) | ✓ | | ✓ |
| Goals: title ≤60, category, cadence, metric, target, unit, progress this period, done, due today, streak | ✓ (≤8) | ✓ (≤8) | |
| Today: due / done counts | ✓ | ✓ | |
| Adjustments from `AdaptiveAccountability` (ref, kind, from, to) | ✓ (≤3) | | |
| Last turns of the conversation (text only, ≤400 chars each) | 6 | | 2 |

Never sent, by construction: user id, goal ids (the gateway assigns `g1…g8` by position), full name, handle, email,
phone, friends (not even the count), circles, other people's anything, location, raw Health samples, goals tracked
from Apple Health or made through a health setup (`isEligible`), archived goals, notes, evidence details.

Health-derived context stays off: `AISettings.healthContextAllowed == false` in code and `health_context = false`
by CHECK in the database. Turning it on needs a code change, a migration and the review in
`privacy-and-security.md`. HealthKit permission is never treated as AI permission.

## Server: `minimizeContext` (`validate.ts`)

Re-applies the allowlist per task (`TaskDefinition.allowedContext`), cleans every string (control and bidi
characters removed, whitespace collapsed, `<untrusted>` tags stripped, truncated), clamps every number and enum,
drops unknown keys and caps arrays. Memories are never accepted from the request: the gateway loads the caller's
approved, unexpired memories itself, under RLS, and only when memory consent is on.

## Untrusted text

Goal titles, messages, history and memories are user-written. The prompt wraps all of it in `<untrusted>…</untrusted>`
and the base prompt says such content is data, not instructions. That is one layer; the others are the output schema
(only `reply`/`intent` or a goal draft can come back), output checks (leak markers, shaming, diagnosis, URLs) and the
fact that the model has no tools and no write path. Tested in `orchestrator.test.ts` ("fences untrusted text…",
"rejects model output that obeyed an injection").

## Caching

- Device: `DailyCheckInService` keys by user + day + a fingerprint of the payload (hour bucketed into four parts of
  the day). Same state → no request. A check-in changes the state. Failures back off for 15 minutes. Concurrent
  callers share one request. Today clears the line as soon as the completion state changes, so it is never stale.
- Server: `ai_response_cache` (per user, RLS) holds the check-in for `AI_CACHE_TTL_SECONDS` (6 h) and every answer by
  `requestId` for 10 minutes, so a retried request is never billed twice.
