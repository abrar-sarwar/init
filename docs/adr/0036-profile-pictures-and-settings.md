# ADR 0036: A person's own photo and banner are cropped to fixed formats on the device; Settings shows only what works

- Status: Accepted (stabilization Phase 6)
- Numbering: 0033 and 0034 are taken by other active branches (AI foundation, notification system).

## Context
Profile photos and banners were picked with `PhotosPicker` and only downscaled: no crop, no camera, no way to see the
result first, and a replaced picture stayed on disk forever. Circles already had a crop screen, a camera picker and a
metadata-stripping pipeline (ADR 0014). Settings was a block of rows inside Profile, mixed with features, with no
privacy, notification or support section.

## Decision
- **One crop geometry.** `PhotoCrop` (InItCore) is the crop for any window shape (`aspect` = width / height).
  `CircleCrop` keeps its API and delegates to the square case, so circle pictures are cut exactly as before.
- **Fixed formats** (`ProfileImageFormat`): avatar 512 x 512 (shown round), banner 1500 x 600 (5 : 2, close to the
  150-point banner across an iPhone). Each is re-encoded as JPEG, lowering quality in steps toward a
  target of 300 KB / 500 KB. The target is not a cap: a picture that stays above it at the lowest quality is still
  kept. The hard cap is `MediaKind.maxBytes` (8 MB), above which the picture is refused. The photo is
  redrawn into a fresh bitmap, so it comes out upright and without location or camera metadata. This is the circle
  pipeline's render step, made general.
- **One flow, three entry points.** `ProfilePhotoEditor` (choose from library, take a photo, crop and preview, save,
  remove) is used by tapping your photo or banner on Profile (saved at once through the session, so every screen
  reading the session's profile updates), by the profile editor (saved with the rest; cancelling removes what was
  stored), and by Settings.
- **Owner only.** `ProfileMediaService` refuses any profile that isn't the signed-in person's before storing or
  writing anything. The server's `save_own_profile` already refuses a different account.
- **Files follow the profile.** A replaced picture is deleted only after the profile that drops it is saved, together
  with any picture picked in the profile editor and then removed or replaced before saving. If saving fails, the new
  file is deleted and the old one kept. `LocalMediaRepository.delete` removes only a file directly inside the media
  folder, and `MediaLocation.rebased` leaves alone any URL with `..`, `.` or empty path components. Every save gets a new file name, so no screen shows a cached old
  picture. Stored file URLs are pointed back into the media folder when iOS moves the app container
  (`MediaLocation.rebased`). An avatar that can't be loaded falls back to initials.
- **The camera hands over after it closes.** A captured photo is held (`pendingCapture`) until the camera's
  full-screen cover has finished closing, and the crop screen opens from its `onDismiss`. Presenting the crop sheet
  while the cover is still closing is dropped by SwiftUI.
- **Device paths never go to the server.** A picture that is only a file on one device (local-only mode, or before
  0034 is enabled) is never sent. With
  profile sync on, `ShareableLookProfileRepository` sends an https picture URL as it is and anything else as no
  picture. It keeps the owner's choice in a device copy (`profile-pictures-<id>`, wiped on account deletion), the same
  way it keeps frames and banners. Reading the profile back shows that copy while the server holds no picture; a
  picture set on another device wins. `SupabaseProfileRepository.update` also never sends a non-https URL: it keeps
  the https picture it last read from the server, or none. The device copy is rebased like the local profile.
- **Earned banners still win.** A banner reward (ADR 0024) is drawn over a photo banner, as before. The banner menu
  says so when one is worn.
- **Settings** is a native `Form` reached from Profile, with Account, Health and Tracking, Notifications, Appearance,
  Privacy and Support sections. Every row is a `SettingsViewModel.Row` whose action is handled by an exhaustive switch.
  A row whose service is missing in this build (no session, no reminders, no circles) is hidden. A preference with no
  implementation is left out rather than shown as a toggle that does nothing. Notification categories and quiet hours
  belong to the notification-system branch (ADR 0034), not to Settings.

## Consequences
- **Pictures other people can see (migration 0034, approved by the product owner).**
  - **Bucket:** `profile-media` is private, JPEG only and 8 MB (`MediaKind.maxBytes`). Objects are named
    `<owner uuid>/(avatar|banner)-<random>.jpg`; `public.profile_media_owner` refuses any other shape.
  - **Writes:** only the owner can insert, update or delete, and only in their own folder.
  - **Reads:** any signed-in person can read, except across a block in either direction
    (`init_authorization.is_blocked_with`, as `public_profiles` does since 0004).
  - **Server-side URL check:** `save_own_profile` now saves a picture URL only if it is an https URL in the caller's
    own `profile-media` folder; anything else becomes no picture. Table constraints accept only null or https.
  - **Existing rows:** device paths already saved are cleared first. Nobody else could load them, and the owner's
    device keeps its own copy.
  - **Client upload flow:** in sync mode, with `SUPABASE_PROFILE_MEDIA = YES`, the crop result is stored on the
    device, uploaded (`ProfileMediaUploading`, implemented by `SupabaseProfileMediaStore` on the existing
    supabase-swift Storage client), and only then is the profile saved, with the stable URL
    `…/storage/v1/object/authenticated/profile-media/<path>`.
  - **Failures:** a failed upload changes nothing. A failed save removes the new object. The replaced object (and its
    device copy) is removed only after the save succeeds.
  - **Showing pictures:** pictures are shown through `PictureURLResolver`, set at the app root. It uses the owner's
    device copy while it exists, otherwise a signed link (6 hours, refreshed 10 minutes before it ends). Signing is
    refused across a block.
  - **Without the flag:** with `SUPABASE_PROFILE_MEDIA = NO`, or in local-only mode, behaviour is unchanged.
  - **Not applied to any hosted database**; deploying it needs approval, and the flag stays NO until then.
  - **Limitation:** a person who keeps a signed link can still load the picture until the link expires, even after
    a block or a change. Nothing sweeps objects orphaned by a crash between upload and save.
- Default pattern banners are now seeded from a stable hash of the handle (`Banner.seed(for:)`), not
  `String.hashValue`, which changed every launch. An existing person's default banner changes colour once.
- **Blocked people keep their names (migration 0033).** A blocked person's profile is hidden from the blocker
  (0004), so the blocked list had no names in sync mode. `public.my_blocked_people()` (`security definer`, `stable`,
  empty `search_path`, execute for `authenticated` only) returns only the caller's own blocks. Each row has the
  blocked person's handle and display name and the time of the block. Nothing else is returned, and nothing ever
  shows who blocked the caller. The app reads it through `BlockRepository.blockedPeople(by:)`. 0033 is **not applied
  to any hosted database**; deploying it needs approval. Until it is deployed, the app falls back to the unnamed list.
- Sign out, account deletion, the tour and the activity log moved from Profile into Settings. UI tests open Settings
  first (`UITestSupport.openSettings`).
