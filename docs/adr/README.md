# Architecture decision records

| # | Decision |
|---|---|
| [0001](0001-xcodegen-project-generation.md) | Generate the Xcode project with XcodeGen |
| [0002](0002-modular-swift-package.md) | Put all real code in a local SwiftPM package with strict module boundaries |
| [0003](0003-pure-progression-engine.md) | Keep the progression engine dependency-free |
| [0004](0004-evidence-classification.md) | Evidence classification is metadata, never a weight |
| [0005](0005-configuration-and-credentials.md) | xcconfig → Info.plist configuration with credential guards |
| [0006](0006-supabase-backend.md) | Supabase as the backend, accessed only with the anon key behind RLS |
| [0007](0007-toolchain-macro-constraints.md) | Avoid Xcode-only macros where it keeps the package verifiable with plain SwiftPM |
| [0008](0008-themes-as-data.md) | Themes are Codable data resolved through the environment |
| [0009](0009-google-sign-in.md) | Native Google sign-in via the official SDK, exchanged with Supabase Auth |
| [0010](0010-pods-from-real-membership.md) | Pods are members-only, block-aware and built from real membership |
| [0011](0011-pea-pod-brand-layer.md) | The pea-pod brand layer is drawn in SwiftUI with system fonts and no new dependencies |
| [0012](0012-collective-progress-and-dashboard.md) | Collective progress comes from opted-in commitments; Today is assembled from the same stores |
| [0013](0013-friends-presence-shared-focus-group-challenges.md) | Friends, presence, shared focus and group challenges on the server |
| [0014](0014-circle-identity.md) | Circle identity (picture) is separate from the living pod |
| [0015](0015-onboarding-garden-and-milo-character.md) | Onboarding is one growing garden, and Milo is a drawn character system |
| [0016](0016-achievement-engine.md) | Achievements are a pure fold over idempotent events; health is evaluated only on the device |
| [0017](0017-group-commitments-and-circle-activity.md) | Group commitments run in three modes; a metric's sharing class decides what may be added or ranked |
| [0018](0018-rewards-growth-and-milo-reactions.md) | Rewards come from one idempotent grant service; Milo's growth is derived and never decays; the server grants only what it can check |
| [0019](0019-wrapped.md) | Wrapped is built on the device from local data; sensitivity classes and a preview gate decide what is shared |
| [0020](0020-profile-cosmetics.md) | Profile frames and banners are drawn from tokens, equipped through one validated function, and shown only to people already allowed to see the profile |
| [0021](0021-automatic-group-contributions.md) | Automatic group contributions are derived on the device, one number per day, and sent only when they change |
| [0022](0022-group-commitment-creation-and-tracking-link.md) | Members start gentle group commitments, the circle is invited, and each person's counting method stays on their device |
| [0023](0023-circle-achievements.md) | Circle achievements are decided on the server from a circle's own commitments, and are at least as hard to forge as personal ones |
| [0024](0024-verifiable-profile-rewards.md) | Frames and banners other people see are backed by something the server verifies; growth ones stay private to the owner |
| [0029](0029-shared-circles.md) | Circles are shared through the server, and the server, not the client, decides who is in one |
| [0030](0030-goal-matching-and-focus-2.md) | Goal matching and Focus Mode 2.0 are built on group commitments, the achievement engine, shared rooms and a timestamp clock |
| [0031](0031-tracking-policy-and-day-counted-goals.md) | One tracking policy decides how a goal is checked in; weekly occasion goals count days |
| [0032](0032-one-source-of-truth-for-goal-progress.md) | Recorded activity, qualifying activity, goal progress and completion events are kept apart; every feature reads qualifying activity from one function |
| [0033](0033-init-ai-gateway.md) | InIt AI goes through one authenticated, model-agnostic gateway; the model never acts; off by default |
| [0034](0034-notification-system.md) | One notification pipeline: deterministic rules decide, presentation has four levels, AI only advises |
| [0035](0035-objectives-and-similar-goals.md) | Broad outcomes get optional supporting commitments linked by one field; similar goals are warned about, never merged |
| [0036](0036-profile-pictures-and-settings.md) | A person's own photo and banner are cropped to fixed formats on the device; Settings shows only what works |
| [0037](0037-editable-today-layout.md) | Today's section order, hidden sections and goals put first extend the per-account dashboard record on the device; not synced (no backend table) |
| [0039](0039-personal-goal-sync.md) | Personal goals and check-ins get an owner-only server copy (whole JSON documents, outbox, no HealthKit readings); the phone stays the working copy |
| [0038](0038-milo-grounded-numbers-and-actions.md) | Milo's numbers come from InIt as whole InIt-written sentences; actions are typed, built by InIt and confirmed |
| [0040](0040-milo-conversations-and-ai-alpha-access.md) | Milo conversations stay on the device per account; InIt AI alpha access (allowlist, pause) is enforced by the server before any provider call |
| [0041](0041-friend-profile.md) | A friend's profile shows only what a friendship earns: one server function filters circles, running challenges, mutual friends, achievements and shared goals (never a private one); pictures are own-folder paths and the banner is for friends only |
| [0042](0042-progressive-disclosure.md) | Screens show the essential with one accented action; the rest is one tap away, and saved arrangements are kept |
