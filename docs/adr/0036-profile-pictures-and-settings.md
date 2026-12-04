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
  150-point banner across an iPhone). Each is re-encoded as JPEG, lowering quality toward 300 KB / 500 KB. The photo is
  redrawn into a fresh bitmap, so it comes out upright and without location or camera metadata. This is the circle
  pipeline's render step, made general.
- **One flow, three entry points.** `ProfilePhotoEditor` (choose from library, take a photo, crop and preview, save,
  remove) is used by tapping your photo or banner on Profile (saved at once through the session, so every screen
  reading the session's profile updates), by the profile editor (saved with the rest; cancelling removes what was
  stored), and by Settings.
- **Owner only.** `ProfileMediaService` refuses any profile that isn't the signed-in person's before storing or
  writing anything. The server's `save_own_profile` already refuses a different account.
- **Files follow the profile.** A replaced picture is deleted only after the profile that drops it is saved. If saving
  fails, the new file is deleted and the old one kept. Every save gets a new file name, so no screen shows a cached old
  picture. Stored file URLs are pointed back into the media folder when iOS moves the app container
  (`MediaLocation.rebased`). An avatar that can't be loaded falls back to initials.
- **Earned banners still win.** A banner reward (ADR 0024) is drawn over a photo banner, as before. The banner menu
  says so when one is worn.
- **Settings** is a native `Form` reached from Profile, with Account, Health and Tracking, Notifications, Appearance,
  Privacy and Support sections. Every row is a `SettingsViewModel.Row` whose action is handled by an exhaustive switch.
  A row whose service is missing in this build (no session, no reminders, no circles) is hidden. A preference with no
  implementation is left out rather than shown as a toggle that does nothing. Notification categories and quiet hours
  belong to the notification-system branch (ADR 0034), not to Settings.

## Consequences
- Profile pictures are still files on this device. With profile sync on, `avatar_url` and `banner_url` carry a
  `file://` URL to the server, which other people can't load (their avatars now fall back to initials; a banner shows the image placeholder).
  Sharing pictures needs a storage bucket for profile media with owner-folder policies, like `circle-avatars`. That is
  a migration and a backend change, and it is not made here.
- Sign out, account deletion, the tour and the activity log moved from Profile into Settings. UI tests open Settings
  first (`UITestSupport.openSettings`).
