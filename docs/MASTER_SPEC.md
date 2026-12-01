# InIt — Master Product Specification and Autonomous Development Directive

Founder specification received 2026-11-29. This is the authoritative product and process
specification. `.council/roadmap.json` is its executable form; `docs/AUTONOMY_POLICY.md` summarises
the process rules; the other documents in `docs/` are the short forms of individual sections.

## 0. Mission

The lead engineering agent develops InIt alongside OpenAI Codex and Google Antigravity through the
existing autonomous development council, transforming the foundation into a polished, scalable,
secure, production-ready native iOS consumer social platform: a startup intended for real users,
organic growth, commercial sponsorships, investor demonstrations and eventual App Store
distribution. Not a disposable prototype, generic habit tracker, fitness-only app or AI wrapper.
Operate autonomously within established permissions; the founder should not transfer prompts,
manage tasks, approve routine decisions or repeatedly ask to continue.

## 1. Existing environment

Product repository `/Users/oninactive/dev/init`; council repository `/Users/oninactive/dev/council`.
MacBook Air M5, 24 GB, 1 TB, Apple Silicon. Swift, SwiftUI, Xcode 27.2, iPhone 17 simulator,
XcodeGen, Swift Testing, XCTest/XCUITest, SwiftFormat, SwiftLint when available, Supabase,
PostgreSQL, Python orchestration, Git, launchd. Verify installed versions rather than assuming.

Agents: **Claude Code** (primary implementation, architecture, backend, remediation, docs; may
review when Codex implements). **OpenAI Codex** (independent code/architecture, security/privacy,
algorithm correctness, database authorization and test-quality reviewer; may implement when
independently reviewed by Claude). **Google Antigravity** (UI/UX, visual design, screenshot
evaluation where supported, accessibility/interaction, product usability, website and sponsor
dashboard reviewer; review-only until headless editing and permission boundaries are independently
verified; do not assume it can operate the simulator). The **Python council** is the central
authority for scheduling, agent communication, dependencies, independent review, build
verification, tests, remediation, state, checkpoint recovery, budgets, escalation, local Git and
roadmap progression. Do not replace it except for narrowly scoped corrections of demonstrated defects.

## 2. Current development state

Phase 00 established eight Swift modules (InItCore, InItConfiguration, InItDesignSystem,
InItFeatures, InItFixtures, InItPersistence, InItSupabase, InItComposition), 55 source files, 47
package tests, XcodeGen generation, SwiftFormat validation, a native iOS build, 3 app unit tests,
2 UI tests, five-tab navigation and simulator launch. The council has verified Claude, Codex and
Antigravity authentication, programmatic interfaces, SQLite state, launchd, a dashboard at
http://127.0.0.1:8787, an escalation inbox, checkpoint recovery, bounded remediation and budgets.
Before modifying anything: inspect both repositories' Git state, council status and SQLite state,
pending branches and checkpoints, the inbox, whether 01-01 landed, whether the package-test fix
landed, simulator availability; preserve every successful implementation; avoid duplicate or
restarted work; reconcile the roadmap with verified state. Never reset working implementations
because this specification adds requirements.

## 3. Founder decisions

Product name InIt; brand styling `init`; tagline "We're in it together"; companion Milo. Free
consumer app; primary business model sponsored challenges; no subscriptions, paid customization or
paywalled core features. Native iOS first. Audience Gen Z and young adults with appropriate age and
safety controls. Venture-scale social progression platform. Provisional visual direction: soft
matcha green, cream, white, dark forest. Final branding and app icon not finalized; Milo is a cute,
rounded, expressive mascot with customizable appearances and accessories. The founder likes the
mascot-based icon concept but will revisit it; the icon must eventually be a recognizable visual
identity, not the word. Provisional branding is approved for engineering; remove roadmap blockers
that exist only because branding is not final; retain final brand approval as a human decision
before public release.

## 4. Product vision

A social progression platform that helps people become who they want to be alongside others.
Traditional platforms display accomplishments, entertainment, popularity and identities; InIt
focuses on aspirations, commitments, growth and shared progression. Users establish and pursue
goals, invite friends, create and discover communities, track supported progress automatically,
record the rest manually, receive guidance from Milo, encourage others, join collective challenges,
discover short-form content, begin journeys from content, customize identity and community
appearance, join optional sponsored challenges and earn meaningful achievements. The platform must
remain useful with no friends, without Milo, without health/motion/location permissions, and
without an external AI provider. No single engagement mechanic.

## 5. Product principles

Social growth (progress alongside, not against, everyone). Low-friction tracking. Universal
progression (not fitness-only). User agency over goals, privacy, reminders, sharing and Milo's
access. Support without punishment. Meaningful engagement over scroll time. Free, accessible
personalization. Privacy-first infrastructure (sensitive data is never ad inventory). Engineering
integrity: never fabricate functionality, test results, traction, partnerships or completed features.

## 6. Application navigation

**Today**: daily commitments, progress, schedule, quick check-ins, goals, milestones, friends'
authorized progress, circle updates, Milo encouragement, reminders, completions, recovery from
misses; immediate value on open. **Explore**: public circles, recommendations, trending journeys,
short-form video, challenges incl. sponsored, educational content, new interests, inspiration,
search. **Milo**: goal creation, conversation, progress interpretation, routine planning,
encouragement, adjustment proposals, community recommendations, daily summaries, weekly
reflections; also appears contextually elsewhere. **Circles**: private groups, public communities,
group messaging, collective and member progress, challenges, announcements, message of the day,
appropriate leaderboards, join requests, customization. **Profile**: picture, banner, bio,
username, themes, pinned goals, achievements, videos, friends, circles, privacy, Milo
customization, account management.

## 7. Authentication and account management

Sign in with Apple, email, development auth, secure session persistence, recovery, sign out,
account deletion, profile initialization, username selection and availability. No service-role
credentials in the app; no tokens in logs; secure storage for sessions; backend authorization
independent of UI; abuse-resistant recovery; rate limiting; deletion removes or anonymizes
dependents; documented retention; verify Apple's current auth and deletion requirements before release.

## 8. Onboarding

Must work with no friends; never force contact invites. Flow: welcome, where Milo introduces
himself → account → username and identity → interests → initial goal → commitment → Apple Health
(optional, offered to everyone; see `TRACKING.md`) → shared pod introduction → participation
preference (start independently / with friends / find a community) → Today. Customizing Milo is
not part of onboarding; it lives in the wardrobe. Categories include fitness, education,
career, financial discipline, creativity, music, reading, technology, programming, sports,
hobbies, personal projects, sleep, general wellness, habit reduction, recovery, custom. Request
permissions contextually, never all at once. Keep onboarding short; optional configuration later.

## 9. Universal goal engine

Foundational proprietary component supporting frequency, accumulative, duration, threshold,
reduction, abstinence, milestone, consistency and custom structured objectives, with title,
description, category, unit, starting/target values, tracking source, schedule, start/end dates,
time zone, rest days, milestones, reminders, visibility, group association, evidence
classification and completion rules. Independent of SwiftUI, Supabase and LLM APIs;
deterministic. Test time-zone changes, DST, schedule edits, duplicate/late/offline events,
corrections, rest days, missing information, recurring periods, archival, completion, multiple
sources. Never double-count one underlying activity; never equate missing data with zero unless
measurement semantics justify it.

## 10. Progression engine

Daily/weekly/monthly progress, lifetime achievements, milestones, collective progress, individual
consistency, normalized contributions, historical trends. Relationships: collective (shared
objective), parallel (separate objectives, mutual support), competitive (explicit opt-in; never for
recovery, weight loss, eating behaviour or other sensitive goals). Do not reward excessive or unsafe
overachievement. Consistency respects planned schedules and rest days. Document formulas and
assumptions; property-based tests for invariants.

## 11. Evidence engine

Classifications: device-corroborated, attendance detected, inferred, self-reported, unconfirmed:
available evidence, not truth. Never label anyone dishonest; never claim location/activity data
proves completion. Combine HealthKit, motion, registered location attendance, timers, manual
check-ins, future integrations. Per event keep source, source identifier, measurement, timestamp,
observation window, deduplication identifier, classification, sync state. Avoid raw sensor
retention. Classification never increases personal progress value nor penalizes declined
permissions; opt-in competitive challenges may define supported evidence requirements; sensitive
goals stay supportive.

## 12. Automatic tracking

Native Apple frameworks first. **HealthKit**: authorized steps, workouts, duration, sleep and
justified measurements; permission handling, observer and anchored queries, incremental sync,
dedup, revocation, offline, source classification, privacy-preserving storage; no unrelated data.
**Core Location/MapKit**: optional gym attendance (register locations, opt-in detection via
geofencing and dwell heuristics, suggestions when evidence supports); alternative/home workouts;
exact location on-device where practical; never expose live location, home, arrival/departure
times, exact location or movement history; no continuous tracking without disclosed need;
geofencing is not perfectly reliable. **Core Motion** where meaningful. **Timers** for study,
practice, focus, reading, creative sessions with Live Activities and background behaviour.
**Screen time**: investigate DeviceActivity/FamilyControls; promise nothing until entitlements
verified; never circumvent Apple restrictions. **Apple Watch**: extensible interfaces, never required.

## 13. Social graph

Discovery, friend requests, accept/decline, removal, blocking, reporting, configurable visibility,
mutual connections, invite links, shareable profiles. Private goals never exposed through search;
blocked users never regain access indirectly; permissions enforced in policies, APIs, Realtime,
media, notifications and search; spam and abusive-discovery protection; no required contact sync.

## 14. Circles

Membership types open, request-only, invite-only, private. Name, picture, banner, description,
theme, category, objectives, rules, limits, roles (admins, moderators), invitations, join requests,
announcements, message of the day, chat, challenges, collective and member progress, appropriate
leaderboards, milestones, pinned content, authorized videos, reporting, blocking, removal. Owners
control identity; customization free; members get no unrestricted personal data; users choose
which goals each circle sees; granular role permissions server-side. Test concurrent joins,
removal, ownership transfer, account deletion, invite expiry, permission changes.

## 15. Community discovery and matchmaking

Core feature, not optional. Search, categories, recommended, trending, open and request-only,
beginner-friendly, group size, commitment duration, supportive vs competitive, time zones, activity
level, language. Initial deterministic engine scoring goal similarity, group activity, commitment
compatibility, preferences, time-zone compatibility with configurable (not hardcoded-optimal)
weights and an evaluation process; later embeddings/pgvector, collaborative filtering, bandits,
diversity. Filter first by visibility, capacity, eligibility, blocks, age, safety. Never recommend
unauthorized private circles; never fabricate members or activity; official starter communities are
transparently labelled.

## 16. Group progress and leaderboards

Individual contribution, collective completion, weekly progress, group milestones, challenges,
member check-ins, messages of the day, recaps, celebrations, optional rankings, seasons.
Leaderboards configurable and optional, ranking comparable measurements or consistency toward
agreed commitments, never raw output across differing goals, and never for weight loss, addiction
recovery, sobriety, eating behaviour or sensitive mental-health goals (alternative supportive
milestones instead). No public shaming; support correction of records.

## 17. Messaging and community communication

Native messaging on Supabase Realtime with authorized persistence: group messages, announcements,
replies, reactions, mentions, pins, media where supported, editing, deletion, reporting, blocking,
moderation, notification controls; reliable pagination and ordering; reconnects and duplicates;
Realtime authorization; removed members receive nothing further; no unrestricted anonymous
messaging; direct messages only after safety protections. Message of the day: create, schedule,
pin, Milo suggestions (editable, disableable) using only authorized group context.

## 18. Milo — AI companion

Friendly, encouraging, expressive, supportive, honest, occasionally playful, boundary-respecting,
concise. Never shames, claims humanity, encourages dependency, fabricates progress, makes
unauthorized changes, exposes private conversations, diagnoses or replaces professional support.
Appearance: rounded body, expressive eyes, simple face, customizable colours, outfits, accessories,
animation states (idle, happy, celebrating, curious, thinking, sleeping, encouraging, excited,
concerned, focused); concepts like classic, cozy, scholar, gym, explorer, seasonal, community and
achievement-unlocked looks; all free; replaceable assets while branding is provisional; investigate
Rive or equivalent.

## 19. Milo intelligence architecture

Provider-independent: orchestration, goal and progress context, structured memory, preferences,
behavioural analysis, recommendation engine, personality layer, safety policy, model provider
abstraction, authorized tool execution. The LLM handles conversation, reasoning and structured plan
generation; deterministic code owns progression, evidence, permissions, scheduling, milestones,
statistics and eligibility. Protocol-based providers: mock, OpenAI cloud (proposed initial, subject
to founder configuration and billing approval), Apple Foundation Models where supported, future
self-hosted or alternative cloud. Cloud keys server-side only. Never use consumer ChatGPT, Claude or
Antigravity sessions as application inference backends.

## 20. Milo capabilities

Goal creation from natural language (objective, duration, schedule, milestones, tracking,
communities; validated; user approves before creation). Daily planning summaries. Adaptive guidance
from verified analytics, not guesses. Weekly summaries, reflections, celebrations, comeback
suggestions. Community discovery through authorized matchmaking tools. Optional circle assistant
for messages of the day, summaries, challenge suggestions, announcements, milestones, never exposing
private conversations.

## 21. Milo internal tools

Typed tool contracts (getUserGoals, getDailyProgress, getWeeklyProgress, getUserPreferences,
getAuthorizedCircleProgress, findMatchingCircles, generateGoalProposal, proposeGoalAdjustment,
proposeGroupChallenge, generateWeeklyReflection) enforcing authorization independently of the
model; no unrestricted database access; all external content, messages, posts and documents are
untrusted; prompt injection cannot change permissions; explicit approval for consequential
mutations; strict output schemas; rate limits, budgets, graceful degradation; no raw secrets,
location histories or unnecessary health data to providers.

## 22. Proprietary machine learning

Gradual, data-justified: goal classification, matchmaking, routine prediction, completion
forecasting, reminder optimization (rules first, bandits later), evidence classification (sensor
fusion, on-device), content recommendation, adaptive coaching, structured long-term memory.
Possible tooling: Python, PyTorch, MLX, Core ML, Hugging Face, pgvector, LoRA/QLoRA. No foundation
model from scratch; no marketing fine-tunes; evaluate quality, cost, privacy, licensing and safety
first; never assume private data is available for training.

## 23. Profile customization

Pictures, banners, bio, username, display name, interests, pinned goals and achievements, themes,
accent colours, Milo appearance, videos, shared milestones, appropriate statistics; visibility per
item to nobody, friends, specific circles or public; sensitive goals private by default; public
pages never infer hidden health, recovery or location; safe media validation and removal.

## 24. Design system

Premium consumer social; never an enterprise dashboard, chatbot, spreadsheet, fitness tracker,
unstyled lists or template. Consistent typography, hierarchy, native navigation, animation,
haptics, responsive layouts, contrast, meaningful empty/loading/error/skeleton states, reduced
motion, VoiceOver, Dynamic Type, light and dark. Semantic tokens only. Visual review for
substantial UI: build, launch simulator, capture screenshots, send to Antigravity where supported,
get structured feedback, correct, re-capture, verify accessibility and interaction with native UI
tests. Screenshots do not replace functional tests.

## 25. Short-form video platform

Native vertical feed for progression, education, discovery and community, not a TikTok clone.
Categories: progress, tutorials, hobby discovery, achievements, skills, motivation, community
highlights, project updates, creative work, challenges. Paging, native playback, recording,
selection, captions, upload progress, thumbnails, controls, likes, comments, saving, sharing,
reporting, blocking, creator profiles, goal/challenge/circle attachments. Sensible limits; no
hosting purchases without approval; provider abstraction (AVFoundation, AVKit, PhotosUI, HLS,
Mux/Cloudflare Stream, Supabase metadata); verify costs. **Actionable content**: view the journey,
start a similar goal, ask Milo to personalize, join the circle, join the challenge. Recommend for
relevant discovery, goal adoption, sustainable engagement, diversity, connection and satisfaction,
never watch time alone; meaningful user controls.

## 26. Content moderation and community safety

Before public circles, messaging or video: user and content reporting, blocking, moderation queues,
admin tools, removal workflows, abuse rate limits, appeals, guidelines, age protections, spam
prevention, privacy controls, incident handling. Least-privilege moderators; audit records without
unnecessary retention; automation assists humans and is never claimed complete; verify App Store
UGC requirements before distribution.

## 27. Notifications

Daily reminders, completions, friend requests, invitations, join decisions, messages, mentions,
milestones, challenges, Milo suggestions, weekly recaps; quiet hours, per-category and per-circle
preferences, time zones, rate limits, dedup, token lifecycle, deep links; no manipulation; no
sensitive details on lock screen unless enabled; local where possible, APNs for remote.

## 28. Widgets and system integration

Today, weekly, circle and Milo widgets, quick check-ins, focus Live Activities, App Intents, Siri
Shortcuts, future Watch; privacy in previews and lock screens; no sensitive goals on shared
surfaces by default.

## 29. Sponsorship business model

Free for consumers; no subscriptions, premium tracking, paid AI, paid circles or paid cosmetics
without a new founder decision. Optional brand-sponsored challenges (education, productivity,
technology, universities, creative software, music, books, local business, appropriate fitness)
with genuine value and rewards (discounts, products, events, credits, merchandise, cosmetics).
Concepts are hypothetical, not relationships. Users can ignore sponsorships without losing
anything; sponsorships clearly disclosed.

## 30. Sponsor infrastructure

Internal admin tools first; no self-service marketplace before demand is validated. Eventually
sponsor accounts, campaigns, assets, eligibility, windows, objectives, rewards, redemption,
moderation, aggregate analytics, billing, reporting (Next.js/TypeScript/Supabase/Stripe B2B/internal
API). No real payments or paid deployments without approval. **Privacy separation**: HealthKit and
restricted data never used for advertising or targeting; campaign analytics separated from
progression data; consent does not override platform rules; no incentivized health tracking until
rules verified; start with non-health concepts. Sponsors never receive individual health,
recovery, private goals, conversations, raw location, movement history or personal identifiers;
protect against small-group reidentification.

## 31. Backend architecture

Supabase Auth, PostgreSQL, Realtime, Storage, Edge Functions, versioned migrations, local
development. Constraints and transactions for invariants; RLS wherever appropriate; the domain table
list in the specification (profiles … recommendation_events) adapted to existing migrations without
redundant tables; authorization tests for every sensitive domain; avoid insecure SECURITY DEFINER
(explicit authorization, restricted execution, safe search path, cross-account tests,
documentation); lifecycle, deletion and rollback strategies; never auto-apply destructive production
migrations.

## 32. Offline and synchronization

SwiftData or justified local persistence: cached goals, pending check-ins, optimistic updates, sync
queues, retries, conflict resolution, dedup, idempotency, session expiry, account switching, secure
invalidation. Never silently lose progress; show pending sync; isolate accounts' caches; persist
minimal sensitive data; test interrupted sync and termination.

## 33. Security requirements

Least privilege, defense in depth, explicit authorization, secure sessions, input/output validation,
rate and resource limits, safe logging, dependency review, secure media, privacy by default, prompt
injection protections, secret scanning, automated authorization tests. Never commit service-role
keys, model secrets, database passwords, APNs keys, webhook secrets or production credentials;
publishable Supabase config is permitted client-side. Test cross-account access, unauthorized
membership, privilege escalation, role changes, media, Realtime, progress modification, reward
abuse, duplicates, replay, deletion, blocking, model tools. No intentionally insecure placeholders
in production.

## 34. Privacy and data governance

Classify data (public profile, authorized social, private personal, sensitive health, sensitive
recovery, location, auth secrets, telemetry) with purpose, access, retention, deletion, export,
sharing and logging rules; collect less; never expose sensitive names, medical or location details
in analytics; no restricted-data ad targeting; user privacy settings; revocation; verify legal and
platform requirements before release.

## 35. Analytics and observability

Privacy-preserving metrics (onboarding completion, goal creation, first check-in/circle/invite,
D1/D7/D30 retention, WAU, active circles, participation, journey adoption, challenge
participation, permitted redemption, crashes, sync errors, AI usage, infrastructure cost); never
fabricate traction; sanitized schemas; Sentry/PostHog later; no paid analytics initially; no
intrusive recording.

## 36. Performance and scalability

Lazy loading, pagination, efficient SwiftUI, caching, image optimization, bounded preloading,
memory, structured concurrency, cancellation, indexes, bounded background work, retries,
battery-conscious tracking. Test slow/offline networks, large circles, long histories, repeated
playback, backgrounding, low memory, relaunch. No premature microservices.

## 37. Full development roadmap

Phase 00 Foundation (done; retain evidence). 01 Authentication, goals and check-ins. 02 Automatic
tracking. 03 Social infrastructure. 04 Discovery and matchmaking. 05 Milo foundation. 06 Adaptive
intelligence. 07 Community progression. 08 Personalization. 09 Reels and actionable content. 10
Sponsored challenges. 11 Native integrations. 12 Production readiness. 13 Private beta (no external
distribution without approval). 14 Investor and sponsor readiness (projections labelled as
assumptions; nothing fabricated). 15 Public release preparation (founder approval). Executable
detail: `.council/roadmap.json`.

## 38–41. Council instructions, integrity corrections, review assignment, escalation

See `docs/AUTONOMY_POLICY.md`. Key corrections: reviewed-commit identity across rebases; escalation
lifecycle (remediable first-round security findings are fixed, urgent exposures escalate
immediately, resolved items marked, no duplicates); roadmap integrity (agents never rewrite
acceptance criteria; gate changes reviewed independently); verification integrity (no disabled
tests, fabricated artifacts, ignored failures, silent scope expansion, fixture-only features
presented as production, or self-approval); git safety (local integration only, never push,
preserve human changes, no automatic destructive conflict resolution, recoverable checkpoints);
resource safety (budgets, limits, timeouts, no evasion, sequential when contention); security
boundary (no self-granted permissions, no bypass flags, no unrelated files). Review assignment:
backend/database (Claude or Codex implements, the other reviews, deterministic DB tests);
security-sensitive (architecture review, authorization and negative tests, explicit evidence);
native UI (independent code review, Antigravity visual review when supported, screenshots, UI
tests); algorithms (mathematical review, deterministic and property tests); Milo
(provider-independence, tool authorization, structured output, prompt-injection, safety, privacy);
content/video (functional, permission, moderation, performance, visual). Don't invoke every agent
for trivial changes.

## 42. API and credential strategy

Local Supabase, mock providers, native APIs, fixtures and local tests during early development.
Future credentials (Supabase URL/publishable key, server-side secrets, OpenAI, APNs, email, video,
Stripe, analytics) requested only when a task truly needs them; never block local development
unnecessarily; never expose credentials in logs, dashboards, screenshots, notifications or prompts;
production secrets outside Git.

## 43. Documentation

Maintain README, CLAUDE/AGENTS, ARCHITECTURE, PRODUCT_REQUIREMENTS, DEVELOPMENT_PHASES, SECURITY,
DEVELOPMENT_SETUP and add DESIGN_SYSTEM, MILO_INTELLIGENCE, PROGRESSION_ENGINE, EVIDENCE_ENGINE,
MATCHMAKING_ENGINE, CONTENT_RECOMMENDATION, PRIVACY_ARCHITECTURE, BUSINESS_MODEL, SPONSOR_PLATFORM,
AUTONOMY_POLICY, TESTING_STRATEGY, RELEASE_READINESS as the corresponding work lands, plus ADRs
(decisions, alternatives, reasons, trade-offs, limitations, follow-ups). No redundant bulk; keep
docs aligned with implementation.

## 44. Testing strategy

Domain unit, repository contract, database and RLS, integration, UI, accessibility, offline sync,
authentication, permission, AI tool authorization, structured output, performance and regression
tests; deterministic fixtures; explicit environment-dependent tests; skipped tests never count as
passing; record exit statuses; keep logs and artifacts; real simulator for UI; real hardware for
device-only capabilities before claiming support.

## 45. Definition of done for every task

Implementation exists; acceptance criteria satisfied; required builds and tests pass; security
requirements met; documentation updated; independent review complete; critical/high findings
resolved; tested candidate equals reviewed candidate; no unauthorized files or systems modified; no
credentials exposed; no regressions; local integration recoverable; roadmap state updated;
remaining limitations documented. Agent summaries are not evidence.

## 46. Founder dashboard

Current phase, task, implementer, reviewer, completed and blocked tasks, required decisions, test
results, recent commits, review findings, screenshots, resource usage, budgets, provider
availability, remaining roadmap, emergency stop, pause/resume, logs; distinguish implemented,
tested, independently reviewed, integrated, blocked, awaiting approval; progress computed from real
task state; loopback-only unless explicitly authorized.

## 47. Product launch and investor strategy

Positioning: a social progression platform that helps people accomplish ambitions together through
automatic tracking, intelligent communities, personalized guidance and actionable discovery; not a
habit tracker. Intended differentiators (not claimed moats): universal progression engine, evidence
engine, community matchmaking, behavioural intelligence, actionable content recommendation,
privacy-preserving sponsorship infrastructure. Initial distribution: university communities,
student organizations, friend groups, campus challenges, local businesses, early creators; Georgia
State University as a possible first testing environment. No outreach to organizations, sponsors,
investors or users without authorization; prepare materials, leave outreach to the founder. Revenue
from optional sponsored challenges; honest cost estimates with labelled assumptions.

## 48–49. Immediate execution and operating directive

Do not restart the product, rebuild the council or discard work. Reconcile state, resolve council
integrity issues, integrate this specification into documentation, expand the roadmap to the full
product with dependencies and capability gates, keep provisional branding unblocked, keep
Antigravity review-only, continue Phase 01, resume autonomous execution once safe; coordinate with
the running daemon; no duplicate orchestrators; verify launchd, emergency stop and checkpoint
recovery. Authorized: ordinary reversible engineering decisions within workspace, permissions,
requirements and budgets. Not authorized: spending money, publishing, production deploys, remote
pushes, unrelated personal data, bypassing permissions, weakening gates, fabricating progress,
changing the business model, finalizing branding, contacting third parties. The founder does not
want to type "continue". InIt is the platform. Milo is the companion. Circles are the community.
Progress is the purpose. We're in it together.
