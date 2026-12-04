# Notifications

How InIt notifies people, in the app and on the lock screen. Decision record: ADR 0034. Server side (migration 0032,
`send-push`): `docs/NOTIFICATIONS_BACKEND.md`.

## Map

| Piece | Where |
| --- | --- |
| Domain: `InItNotification`, kinds, categories, levels, artwork, actions | `InItCore/Notifications/InItNotification.swift` |
| Delivery rules (the only copy on the device) | `InItCore/Notifications/NotificationPolicy.swift` |
| Preferences, quiet hours, reminder frequency | `InItCore/Notifications/NotificationPreferences.swift` |
| History, delivery and engagement logs per account; store and server protocols | `InItCore/Notifications/NotificationBook.swift` |
| Advisory personalisation (provider-independent) | `InItCore/Notifications/NotificationIntelligence.swift` |
| Copy library and voice check | `InItCore/Notifications/NotificationVoice.swift` |
| `initapp://` links | `InItCore/Notifications/NotificationDestination.swift` |
| Push payload contract | `InItCore/Notifications/PushPayload.swift` |
| Presenter (one queue for the whole app) | `InItFeatures/Notifications/InAppNotificationPresenter.swift` |
| Overlay window, gestures, haptics, VoiceOver | `InItFeatures/Notifications/InAppNotificationOverlay.swift` |
| Banner, celebration card, confirmation pill, artwork | `InItFeatures/Notifications/NotificationBannerViews.swift` |
| Level 4 full-screen milestone | `InItFeatures/Notifications/MilestoneCelebrationView.swift` |
| Deep-link routing | `InItFeatures/Notifications/NotificationRouting.swift` |
| System callbacks → app | `InItFeatures/Notifications/NotificationEventBridge.swift` |
| Server sync (history, token) | `InItFeatures/Notifications/NotificationSync.swift` |
| Settings screen | `InItFeatures/Notifications/NotificationSettingsView.swift` |
| Notification center | `InItFeatures/Today/NotificationsView.swift` |
| `UNUserNotificationCenter` delegate, app delegate | `InItComposition/PushNotificationController.swift` |
| Debug demo of every level | `InItFeatures/Notifications/NotificationDemo.swift` (Developer tools → Notifications) |

## Sending a notification from new code

In the app (something happened on this device):

```swift
await presenter.post(InItNotification(
    kind: .accountability,
    title: NotificationVoice.line(for: .friendCheckedIn(name: name), seed: eventID),
    body: NotificationVoice.line(for: .circleActive, seed: eventID),
    artwork: .circle(id: circle.id, name: circle.name),
    destination: .circle(circle.id),
    createdAt: now,
    dedupeKey: "checkin|\(eventID)",   // the same event never shows twice
    circleID: circle.id
))
```

Confirming something the person did: `NotificationEventBridge.shared.confirm(MicroFeedback("Saved."))`.

From the server (something happened to someone else): insert through `init_enqueue_notification` in a trigger, as
migration 0032 does. Server copy follows the same voice rules; run new lines through `NotificationVoice.violations`.

## Levels

| Level | What | Examples | Haptic |
| --- | --- | --- | --- |
| 1 | Small pill under the top edge, ~1.6 s | Goal saved, profile saved, check-in logged | soft tap |
| 2 | Floating card with a person/circle/Milo, inline actions, ~4 s (twice as long under VoiceOver) | Friend request, circle check-ins, invitations, messages | light impact |
| 3 | Celebration card with Milo moving and leaves; the existing unlock card for achievements | All done for today, unlocks | success |
| 4 | Full screen: number climbs, Milo arrives, card, optional share | 30-day streak, epic/legendary unlocks, 100 commitments | heavy, then success |

Reduce Motion: everything cross-fades, nothing moves or climbs. VoiceOver: each banner is announced, has Dismiss and its
actions as accessibility actions, and stays twice as long.

## Turning on remote push (not done; needs the owner)

Nothing below has been done. Push to a real device has **not** been verified.

1. Apple Developer: enable **Push Notifications** on the App IDs `com.initapp.ios` and `com.initapp.ios.dev`.
2. Create an **APNs auth key** (.p8). Note its Key ID and the Team ID.
3. Add the entitlement in `project.yml` under the app target's `entitlements.properties`:
   `aps-environment: development` (Development builds), then `make generate`. It is deliberately not there yet: with
   automatic signing, an App ID without the capability makes the phone install fail.
4. Server secrets (needs approval; not run): `supabase secrets set APNS_KEY_ID=… APNS_TEAM_ID=… APNS_PRIVATE_KEY="$(cat
   AuthKey_XXXX.p8)" APNS_BUNDLE_ID=com.initapp.ios APNS_BUNDLE_ID_SANDBOX=com.initapp.ios.dev SEND_PUSH_SECRET=…`
5. Apply migration 0032 and deploy `send-push`, then schedule it (see the backend doc). Both are deploys.
6. On the phone: Profile → Notifications (or the bell → gear) → Turn on notifications. The token is registered with the
   server automatically after that, and removed on sign-out.

Until then the app works fully without push: local reminders and focus alerts, in-app banners, history, settings and the
server history (once 0032 is applied) all work; `registerForRemoteNotifications` simply fails quietly.

## Verification

See the section at the end of this file, written from the actual runs.
