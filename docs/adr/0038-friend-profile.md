# ADR 0038: A friend's profile shows only what a friendship earns, filtered on the server and again on the device

- Status: Accepted (stabilization, friend profile)
- Numbering: 0036 and 0037 are taken (profile pictures and settings, editable Today layout).

## Context
A friend's profile showed a name, a handle and a few buttons. People wanted to see who their friend is: their banner,
their Milo, what they have earned and what they share with you. Every one of those touches privacy: goals can be
private, achievements have their own visibility, Milo has an opt-out (`shows_milo_to_others`), challenge members can
hide their name, and blocks must cut everything off in both directions.

## Decision
- **Who sees what.** Only an accepted friend, never across a block either way, sees anything beyond name, handle, bio
  and photo. A request in either direction is not a friendship. After Remove friend, Block or Accept on the profile
  itself, the screen updates at once from the status the action returns (`FriendProfileViewModel.changed(to:)`).
- **One server function.** `public.friend_profile_details(friend)` (migration 0035) returns `null` for anyone but an
  accepted, unblocked friend, and otherwise:
  - circles both are in;
  - challenges both are active in (joined or paused, not left or removed, the friend not hiding their name) that are
    still running (not ended or completed, `ends_at` ahead, `end_day` not over anywhere);
  - mutual friends, built from the viewer's accepted friendships joined to the friend's, leaving out anyone blocked
    with either of them, then read from `public.profiles` for those ids only;
  - achievements the friend shows to friends that aren't derived from Health;
  - goals that are not private, not archived, not Health-fed, and shared (`goal_circle_shares`) with a circle both are
    in. A private goal never appears in any form: not its title, its count, its progress or a hint that it exists.
  It is `security definer`, revoked from `public` and `anon`, granted to `authenticated`.
- **Progress.** A shared goal's fraction counts only non-Health entries in its current period (the goal's own time
  zone), and a period the owner's device recorded in `goal_period_completions` is shown as done. Personal goals are
  not synced to the server yet, so until goal sync exists the server's goal list is usually empty. The device's
  `FriendProfileRules` apply the same rules to in-memory data.
- **Pictures are paths, and the banner is for friends.** Following ADR 0036 and migration 0034, pictures are object
  paths in the owner's folder of the private `profile-media` bucket. `list_friend_connections` returns `avatarURL`
  and `bannerURL` only when `public.is_profile_media_path` holds, and the banner only for an accepted friend.
  `public_profiles.banner_url` is null unless the viewer is the owner or an accepted friend. The storage read policy
  allows a current avatar to any signed-in person who isn't blocked, and a current banner only to the owner and
  accepted friends. The app loads a friend's pictures only through the picture resolver (short-lived signed links),
  and only when `FriendProfile.shownPicture(_:)` confirms a bare path of the right kind in that person's own folder,
  so a raw https link from anywhere is never loaded.
- **Blocks end friendships.** A trigger on `user_blocks` insert deletes any friendship between the two. 0007's
  `change_friendship` already refuses a request across a block, so a friendship can't come back while the block lasts.
- **Banner order matches Profile.** An earned banner the friend wears, then their photo, then the default pattern,
  seeded by `Banner.seed(for: handle)` (a stable hash, not `hashValue`). Milo uses the same stable seed.

## Consequences
- Existing readers of `public_profiles.banner_url` (none in the app; the app reads banners from
  `list_friend_connections` and the owner's own profile) now get null for non-friends.
- Every filter is enforced twice. The SQL test (`supabase/tests/friend_profile_details.sql`) covers the private,
  archived, unshared and elsewhere-shared goals, the left, removed, hidden, ended and past challenges, mutual friends
  across a block, requests in both directions, anonymous callers, an attacker's https banner and a non-friend reading
  the banner through the view and storage. Mutation runs confirm each check fails when its rule is removed.
- Shared goals stay empty on the server until personal goals sync, which is documented, not hidden.
