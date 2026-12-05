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
| Rich push fields (avatar, circle art, progress, privacy flag) | `InItCore/Notifications/PushRichContent.swift` |
| Art shared by banners, attachments and the expanded view | `InItNotificationUI/NotificationArtView.swift` |
| Expanded (press-and-hold) view | `InItNotificationUI/ExpandedNotificationView.swift` |
| Picture download, PNG render, attachment | `InItNotificationUI/NotificationAttachmentMaker.swift` |
| Enrichment (what the service extension runs) | `InItNotificationUI/NotificationEnricher.swift` |
| Notification Service Extension | `App/NotificationService/NotificationService.swift` (target `InItNotificationService`) |
| Notification Content Extension | `App/NotificationContent/NotificationViewController.swift` (target `InItNotificationContent`) |
| Debug sample pushes (outside the app) | `InItFeatures/Notifications/SamplePushes.swift` (Developer tools → Notifications) |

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

## Outside the app

Every push is sent with `mutable-content` and a category. Two app extensions, both in `project.yml`:

- **Service extension** (`InItNotificationService`). Runs for a moment before a push is shown and calls
  `NotificationEnricher.enrich`. It downloads the actor's photo, or the circle's photo through a one-hour signed URL. The
  download is HTTPS only, times out after 6 s, is capped at 3 MB and must be an image. It then draws InIt's own art for
  the kind and attaches both: "art" for the thumbnail and "photo" for the expanded view. Art by kind: initials on pea
  green, the circle's emblem or initials, the achievement's badge, Milo. Messages are also turned into communication
  notifications (`INSendMessageIntent` with the sender's picture). If anything fails or time runs out, the notification
  is shown as it arrived. The extension reads no app data, holds no session and makes no request except for that one
  picture.
- **Content extension** (`InItNotificationContent`). The press-and-hold view for FRIEND_REQUEST, CIRCLE_INVITE,
  MESSAGE, PROGRESS, ACHIEVEMENT and REMINDER. It shows `ExpandedNotificationView` in Matcha: the picture, a one-word
  label, the title and body, shared progress where there is some, and one line saying what answering does (friend
  request and invitation only). The buttons are the system's, set by the category: Accept / Not now, Join, Reply (text
  input), Cheer, In an hour. Everything comes from the notification itself; nothing is fetched.
- **Private previews** (the person turned off previews, or the content is sensitive). The server sends generic words
  and `private: true`. Nobody's name or photo is downloaded or shown, and Milo stands in, except on an achievement,
  whose badge belongs to the person.
- **Actions.** `PushNotificationController` reads the response synchronously, does the work, then calls the system's
  completion on the main thread. Every action first checks the push's `to` against the signed-in account and refuses
  if they differ (the phone switched accounts after the push was sent).
  - Accept / Not now: friends server. With no friends server (offline development), the Friends screen opens.
  - Join: always opens the join screen, so what is shared is chosen there.
  - Reply: sends as the signed-in person. If it fails, a local "Your reply didn't send" notification appears instead
    of a silent loss.
  - In an hour: re-adds the same content an hour later.
- **Copy.** Plain and specific, with no emoji and no slang ("lock in", "no cap" and similar are banned by
  `NotificationVoice`). Each kind has several variants, picked by a stable seed (`init_notifications.pick` on the
  server, an FNV hash on the device), so the same notification doesn't repeat word for word.

To see it on a simulator, use Developer tools → Notifications → "Outside the app: sample pushes", or launch with
`--ui-test-sample-pushes=all` (or a comma-separated list: `friend-photo,friend-offline,invite,progress,achievement,
reminder,message,message-private,other-account,plain`), then leave the app. The samples are labelled, made up and sent
to nobody. They run the same enrichment code as the service extension, because `simctl push` never launches service
extensions.

## Turning on remote push

Physical-device push has **not** been verified. Owner steps:

1. **Apple Developer** (paid membership). Enable **Push Notifications** on the App IDs `com.initapp.ios` and
   `com.initapp.ios.dev`. With automatic signing, Xcode also creates the App IDs for the extensions
   (`<app id>.NotificationService`, `<app id>.NotificationContent`). They need no capabilities of their own.
2. **Communication Notifications** (optional; gives messages the sender's photo instead of the app icon). Add the
   capability to the app's App ID and `com.apple.developer.usernotifications.communication: true` to the app
   entitlements. Not added: without the capability, signing fails.
3. Create an **APNs auth key** (.p8) and note its Key ID and your Team ID.
4. Add `aps-environment: development` (Development builds) to the app target's `entitlements.properties` in
   `project.yml`, then `make generate`. It is deliberately absent: with automatic signing, an App ID without the
   capability makes installing on a phone fail.
5. **Server secrets** (on the hosted project): `supabase secrets set APNS_KEY_ID=… APNS_TEAM_ID=…
   APNS_PRIVATE_KEY="$(cat AuthKey_XXXX.p8)" APNS_BUNDLE_ID=com.initapp.ios APNS_BUNDLE_ID_SANDBOX=com.initapp.ios.dev
   SEND_PUSH_SECRET=…`
6. Schedule `send-push` (see the backend doc). Migration 0032 and the function are already on the hosted project
   (2026-12-04).
7. On the phone: Profile → Notifications → Turn on notifications. The token is registered with the server after that,
   and removed on sign-out.

Until then the app works without push. Local reminders and focus alerts, in-app banners, history and settings all work;
`registerForRemoteNotifications` fails quietly.

### Physical-device checklist (two phones, two accounts A and B)

- [ ] B turns on notifications and the token appears in `push_devices` for B only.
- [ ] A sends B a friend request. B gets the push in the foreground (in-app banner, no system banner), in the background
  and with the app closed. The title is "A sent you a friend request." and A's photo or initials show as the thumbnail.
- [ ] Long-pressing on B shows the expanded view. Accept makes them friends, on both phones.
- [ ] A circle invitation shows the circle's art. Join opens the join screen and nothing is joined without confirming.
- [ ] A message shows the sender's picture. Reply from the lock screen arrives in the conversation exactly once.
- [ ] A milestone in a shared circle reaches the members, with a progress bar when expanded; the person who caused it
  gets nothing.
- [ ] Previews set to "Never" (or the in-app sensitive setting off): the lock screen shows "New message / Open InIt to
  read it" with no name or face.
- [ ] B signs out. A sends another request and B's phone gets nothing; B's token is gone from `push_devices`.
- [ ] A different account signs in on B's phone: a push still addressed to B is not actionable ("That was for another
  account on this phone").
- [ ] Quiet hours and turned-off categories hold. The same event twice produces one notification.
- [ ] Rich thumbnails show on the banner and lock screen (they cannot be checked on the simulator; see below).

## Verification

Run on 2026-12-04, iPhone 17 Pro Max simulator ("InIt Notifications", iOS 27.2) unless noted; small screen: iPhone SE (3rd generation), iOS 27.2.

- **Verified on the simulator**
  - Both extensions build and are embedded.
  - The app icon shows on the home screen and on notifications.
  - Every sample arrives with its copy.
  - The enricher attaches art (and the photo when it loads). The unreachable photo falls back to initials, with nothing
    blocked and no error shown.
  - All eight expanded views render: friend request, invitation, message, achievement, shared progress, Milo reminder,
    private message, and initials fallback.
  - Each action was pressed and observed in the app's log: Accept → Friends, Join → circle, Reply delivered to the app
    with the typed text, Cheer, In an hour → rescheduled, Accept on another account's push → refused.
  - In-app levels 1–4, swipe-to-dismiss, tap to open, burst folding, center and settings: `NotificationUITests`.
  - Package tests pass, except three `PodFeatureTests` that also fail on `main`.
  - All `supabase/tests/*.sql` pass on a disposable Postgres, including the milestone progress payload.
- **Simulator limitation.** The banner and lock-screen thumbnail did not appear, even for a category without the
  content extension. The attachments are stored by the system and are valid PNGs (418 px art, 300 px photo), so this is
  left to the device checklist.
- **Hosted backend.** Migration 0032 is applied and `send-push` is deployed (2026-12-04). It has no secrets and no
  schedule yet, so nothing is pushed.
- **Not verified.** Remote APNs delivery, the service extension invoked by a real push, communication notifications,
  and two real accounts notifying each other through the hosted backend. These need the steps above and real phones.
