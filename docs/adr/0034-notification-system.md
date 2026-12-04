# ADR 0034: One notification pipeline: deterministic rules decide, presentation has four levels, AI only advises

**Status:** Accepted · 2026-12-03 (branch `feature/notification-system`; ADR 0031-0032 are taken by `stabilize/core`, 0033 and migration 0031 by `feature/init-ai-foundation`)

## Context
InIt had pieces: local goal reminders (`LocalGoalReminderScheduler`), focus alerts (`LocalFocusNotifier`), achievement
celebrations (`AchievementCelebrationCoordinator`), and a Notifications sheet derived from circle state that said "push
notifications aren't part of this build yet". Nothing deduplicated across them, there was no history, no preferences,
no push, no deep links, and every new feature would have invented its own banner. The brief asks for an app people enjoy
opening, so the system must earn attention: fewer, better-timed, recognisably InIt notifications, never guilt.

## Decision

### Domain (`InItCore/Notifications`, Foundation only)
- `InItNotification` is the one value for a banner, a history row and a push. `NotificationKind` raw values are shared
  with the server (migration 0032) and the push payload. Each kind carries its category, presentation level, cooldown,
  and two flags that the rules lean on: `isPersonRequested` (a reminder the person set, a focus session they began) and
  `awaitsAnswer` (a request, an invitation, a message).
- `NotificationPolicy.decide` is the only place delivery rules live, pure and tested: category switch → dedupe key →
  cooldown per person/circle → lock-screen daily cap (by reminder frequency) → quiet hours (lock screen only, held until
  they end) → focus session holds in-app banners → advice. The server applies the same rules before a push
  (`init_enqueue_notification`).
- `NotificationBook` per account holds history (200 items, 60 days), a delivery log and an engagement log (counts only),
  and the preferences. `LocalNotificationBookStore` keeps it on the device (excluded from backup, wiped with the account).
- `NotificationDestination` encodes every target as an `initapp://` link; anything unknown or malformed is ignored.
- `NotificationVoice` holds the copy and `violations(in:)` checks it (no emoji, no guilt phrases, at most one "!"). A
  test runs every line through it. Lines are chosen by a stable hash of a seed, so the same reminder reads the same and
  consecutive days rotate. Comparative lines only appear for people who turned on "Comparisons".

### Intelligence is advisory and provider-independent
`NotificationIntelligenceProviding.advise` returns `asIs`, `delay`, `group` or `suppress`. The policy only applies it
when the person turned on "Smart timing" (default off), only to kinds that can wait, and only to make things quieter: a
delay is bounded to 12 hours and never earlier; requests, messages, invitations, reminders the person set and focus
alerts are never touched. The provider sees `NotificationSignals` only: per-kind delivered/opened counts and the hours the
person is usually active. No message text, goal titles, health values or location. The default is
`RuleBasedNotificationIntelligence` on the device. A Gemini-backed provider would implement the same protocol behind an
Edge Function (keys server-side, ADR 0005), so swapping or removing it changes nothing else. None is wired in this branch.

### Presentation (four levels)
1. **Micro feedback** (`MicroFeedback`): a small pill confirming an action the person just took (goal saved, profile
   saved, check-in logged). Replaces the previous one, never stored.
2. **Social banners**: a floating card from the top with a person, a circle or Milo, inline actions (Accept, Cheer).
   One at a time with a gap, bursts from the same source fold into one ("+4"), a backlog becomes one digest that opens
   the notification center. Swipe up to dismiss, tap to open, hold to keep.
3. **Achievement moments**: the existing unlock card (`AchievementCelebrationCoordinator`, unchanged for ordinary
   unlocks) and an in-banner celebration card for daily accomplishments ("All done for today").
4. **Milestones**: `MilestoneCelebrationView`, full screen, only for `AchievementDefinition.isMajorMilestone` (epic and
   legendary tiers, streaks of 30+ days, 100+ commitments). The test keeps that under a third of the catalog.

`InAppNotificationPresenter` is the single queue; only its overlay observes it, so the screens underneath never
re-render for a banner. On iOS the overlay lives in its own pass-through `UIWindow` above the app, which takes touches
only inside the banner's frame, so banners show over sheets and never shift or block what's underneath.

### System notifications and push
- `PushNotificationController` (Composition) is the `UNUserNotificationCenter` delegate, installed at launch by
  `InItAppDelegate` so a tap that launches the app is still routed. A notification arriving in the foreground for a
  signed-in person is handed to the presenter and the system banner is suppressed (no duplicates). Taps and actions go
  through `NotificationEventBridge`, which holds them until the shell is up (cold start) and routes once.
- Local reminders and focus alerts carry the same `init` payload as a push, so they route the same way.
- Permission is requested only from an explicit action (Notification settings "Turn on", adding a reminder, starting a
  focus session), never at launch.
- The push token is registered after permission (`register_push_device`, which moves a token between accounts on one
  phone) and unregistered on sign-out before the session ends.
- Deep links open as a sheet over the current tab, so the person's navigation stack is kept.

### Not decided here
- The `aps-environment` entitlement is **not** added: the owner's phone install uses automatic signing, and the App ID
  doesn't have the Push Notifications capability yet. See `docs/NOTIFICATIONS.md`.
- Daily/weekly summaries have preferences and a kind, but no producer yet.

## Consequences
- New notification sources only build an `InItNotification` and call `presenter.post` (in-app) or insert through
  `init_enqueue_notification` (server). They get dedupe, limits, quiet hours, history and routing for free.
- Two copies of the rules exist (Swift and SQL). Both are tested; the kind/category tables must change together.
- A deep link can't present while another sheet is already up in the same window; the banner still marks the item read
  and it stays in the notification center.

## Addendum (2026-12-04): rich notifications outside the app

- **Two app extensions.**
  - A Notification Service Extension adds a picture to every push: the actor's or the circle's photo when one loads,
    otherwise InIt's own art for the kind.
  - A Notification Content Extension draws the press-and-hold view.
  - Both live in `project.yml`. Each links one new package product, `InItNotificationUI`, which depends only on
    `InItCore` and `InItDesignSystem`, so the extensions stay small and never touch the app's data, session or
    repositories.
  - UserNotifications, UserNotificationsUI and Intents are linked explicitly: `import` alone didn't link
    UserNotificationsUI, and the content extension crashed at launch.
  - No third-party dependency was added.
- **The art is drawn by the same SwiftUI views as the in-app banners** (`NotificationArtView`), rendered to PNG. So the
  lock screen, the banner and the expanded view show the same initials, emblems, badges and Milo. No emoji anywhere.
- **The picture logic lives in the package** (`NotificationEnricher`), not in the extension. A Debug-only harness
  runs the same code and schedules the result as local notifications, because simulated pushes never launch a
  service extension.
- **Privacy.** The server decides whether a preview is private and says so in the payload (`private`). The device then
  never downloads a photo or shows a name. Every action checks the recipient (`to`) against the signed-in account.
- **Actions finish on the main thread.** The delegate reads the response synchronously and calls the system's
  completion on the main actor. When it finished on another thread, UIKit asserted and the app crashed.
- **Communication notifications** for messages are coded. They take effect only once the App ID has the capability and
  the entitlement is added (not done; it would break signing today).
