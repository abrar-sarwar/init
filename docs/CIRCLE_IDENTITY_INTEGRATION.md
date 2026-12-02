# Circle identity — integration notes

Branch `feature/circle-identity` (worktree `~/dev/init-circles`), on top of main `db74579`.
Decision record: `docs/adr/0014-circle-identity.md`.

## Schema dependency
- `supabase/migrations/0015_circle_identity.sql` — **not applied to any hosted project.**
  Depends on `0001` (`circles`, `circle_members`, `is_circle_admin/member`). Other sessions: use 0016+.
- Adds identity columns to `public.circles`, the private `circle-avatars` bucket (2 MB, JPEG/PNG),
  storage policies, an owner-only guard for admins, and `can_manage_circle_avatar()`.
- Widens `circles` UPDATE to admins, limited by trigger `circles_guard_admin_updates` to
  name, tagline and picture (whitelist; new columns are owner-only by default).
- Still owner-only: ownership, visibility, categories, message of the day, deletion, roles, admitting members.
- Test locally: `docker run` a `ghcr.io/supabase/postgres` container, load the `storage` schema
  (from a running local stack: `pg_dump -s -n storage`), then
  `scripts/db-test.sh <container> supabase/tests/circle_identity.sql`.

## Shared files touched (expect merge conflicts here)
| File | Change |
| --- | --- |
| `project.yml` | `NSCameraUsageDescription` added |
| `InItCore/Circles/Circle.swift` | `identity: CircleIdentity?` field and init param (last, defaulted) |
| `InItFeatures/Circles/CircleEditor.swift` | rewritten UI; view model API: `identity`, `createdCircle`, `canEditIdentity`, `makeIdentityEditor()`, `setBanner`; `setImage`/`emoji`/`avatarURL` removed |
| `InItFeatures/Circles/CirclesView.swift` | `NavigationStack(path:)`, create sheet passes `onEnter` |
| `InItFeatures/Circles/CircleChatView.swift`, `MessagesView.swift`, `CircleOverviewHeader.swift` | use `CircleAvatar` |
| `InItFeatures/Shared/SharedComponents.swift` (CircleRow, CirclePodCard) | use `CircleAvatar` |
| `InItFeatures/Explore/ExploreView.swift`, `Today/NotificationsView.swift`, `Today/TodaySections.swift`, `Challenges/ChallengeDetailView.swift` | avatar added |
| `InItFeatures/Recap/RecapView(+Model).swift`, `InItDesignSystem/Components/ShareCard.swift` | optional `badge` slot on share card |
| `InItFeatures/Developer/DeveloperToolsView.swift`, `DashboardPreviews.swift` | "Circle identity" section; `previewDependencies` helper |
| `Tests/InItCoreTests/SupabaseSchemaContractTests.swift` | `policyTables` ignores `storage.objects`; two new storage/guard tests |
| `App/InItUITests/ChallengeUITests.swift`, `CirclesExploreUITests.swift` | creation now ends on the celebration; tap `circle.celebration.enter` |

New files: `InItCore/Circles/CircleIdentity.swift`, `InItDesignSystem/Circle/CircleArt.swift`,
`InItFeatures/Shared/CircleAvatar.swift`, `InItFeatures/Circles/Identity/*`,
`InItFeatures/Circles/CircleCreatedCelebration.swift`, `Developer/CircleIdentityPreviewLab.swift`,
`scripts/db-test.sh`, `supabase/tests/circle_identity.sql`, tests.

## For other sessions
- Draw any circle's picture with `CircleAvatar(circle, size:)`. Never read `circle.emoji`.
- The picture is not the pod; do not bake members into it.
- Do not change the global Milo character here; the art-direction task is separate.

## Known gaps
- Circles are shared through the server since migration 0029 (`SupabaseCircleRepository`, ADR 0029) whenever the backend and friends
  sync are configured; `LocalCircleRepository` remains for no-backend and development. The server carries `identity_kind`,
  `emblem_id`, the colours, pattern and initials, but a circle PHOTO stays on the device: a circle with a photo is sent as the
  default emblem until the app drives the 0015 `circle-avatars` upload (sign image URLs, private bucket). Realtime for pictures is
  not built; a changed picture shows on the next read.
- Local `LocalCircleRepository.update` lets admins edit all fields (unchanged); the server is stricter.

## Physical-device checklist (camera cannot be tested in the simulator)
1. Fresh install: Create circle → Picture → Photo → Take a photo. iOS asks for camera access; the text reads correctly.
2. Allow: the front camera opens; capture; the crop screen shows the photo upright (portrait and landscape).
3. Retake/cancel returns to the picture editor with nothing changed.
4. Zoom, drag, Use photo: the avatar updates in the editor preview.
5. Deny camera in Settings → the button path shows the system prompt state, the app does not crash, library still works.
6. Take a photo with Location Services on; save the circle; share the stored file (or inspect it in the app container): no GPS/EXIF.
7. Airplane mode: take and crop a photo, save; the picture is kept locally.
8. Kill and relaunch: the picture persists. VoiceOver reads "Circle picture" with the hint.
9. iPad / Mac Catalyst (if shipped): camera button is disabled with its explanation when no camera exists.

## Verification results (2026-12-01)
Run on a simulator created for this work ("InIt Circles") and a disposable local Postgres. Nothing touched a hosted project.

| Area | Result |
| --- | --- |
| `swift test` (package) | 251 + 135 + others, all pass; lint clean |
| Package tests on an iOS simulator (`CirclePhotoPipelineTests`) | pass: GPS/EXIF/TIFF stripped, 512 px JPEG ≤ 2 MB, crop selects the right region, bad/oversized input refused, failed upload keeps the crop and retries, replacing/cancelling deletes unused uploads |
| Migration 0001–0015 on local Postgres (Supabase image + real `storage` schema) | applies cleanly, re-runnable |
| `supabase/tests/circle_identity.sql` | 38 assertions pass (owner/admin/member/nonmember edits, admin limits, role escalation, delete, storage upload/replace/remove/read, anon, bucket config, cross-account read) |
| UI: default pea pod, emblem create, edit, relaunch persistence | pass |
| UI: avatar on overview, chat header, settings, share card, challenge chip, My Circles, Discover, Recommended, Messages, Today, Notifications | pass, screenshots in `~/dev/circle-identity-screenshots/` |
| UI: crop, zoom, reposition, upload, replace, relaunch persistence, remove (generated photo through `--ui-test-sample-photos`, DEBUG only) | pass |

### Not verified
- **System photo picker.** The simulator's PHPicker stayed on "Loading…" while the machine was overloaded by other sessions, so selecting from the real library was not exercised. Everything after the picker is covered by the sample-photo UI test and the iOS package tests. Re-run `testPhotoLibraryFlow` on a quiet machine (seed with `xcrun simctl addmedia`).
- **Camera.** Device checklist above.
- **In-app cross-device sync and realtime.** Not possible: circles are device-local in the app. Verified instead: same-device multi-account propagation (`CircleCrossAccountTests`) and a second database account reading the first account's change (SQL test). Realtime for `circles` is not wired and `circles` is not in the realtime publication.
- **Invitations.** There is no in-app invitation screen that shows a circle (invites are code and share-sheet text), so there is nothing to render a picture on yet. The celebration and invite message use the circle name; the share message is text only.
- **Today contribution card** and the **join-request / milestone notification rows** use `CircleAvatar` but no UI test produces them (they need a shared goal or a second account). The code path is the same component; covered by compile and review only.
- **Offline.** Local media never needs the network, so offline saves work; the failure/retry path is covered by tests with a failing store. A real network-backed store is not built yet.
- **Oversized photos at the UI level** (the picker cannot be driven): covered by `CircleImagePolicy` and pipeline tests.
