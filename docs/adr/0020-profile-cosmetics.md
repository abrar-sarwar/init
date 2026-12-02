# ADR 0020: Profile frames and banners are drawn from tokens, equipped through one validated function, and shown only to people already allowed to see the profile

**Status:** Accepted · 2026-12-02

## Context
ADR 0018 made profile frames and banners ownable and listed them in the wardrobe, but nothing drew them, nothing
stored which one was worn, and other people could not see them. The only thing that decides who may see a
profile is `public_profiles` (any signed-in, non-blocked person) plus relationship tables (friendships, circles,
group challenges).

## Decision
- **Drawing** (`InItDesignSystem`): `ProfileFrameView` / `FramedAvatar` and `ProfileBannerView` draw every frame and
  banner in the catalog (leaf, bloom, meadow, grove) in SwiftUI shapes from colour tokens. A frame keeps its layout box
  and shrinks the picture inside it (a 28 pt row stays 28 pt). An id the design system does not know draws nothing and
  leaves the plain avatar or banner. Nothing is animated.
- **Model**: `UserProfile.equippedFrameID` / `equippedBannerID` (optional; `nil` is unequip; older stored profiles
  decode as none). `FriendProfile` carries the two ids the server returned for an accepted friend.
- **Ownership on the client**: `ProfileRewardsViewModel` wears only an owned item of the right kind, and clears a stored
  choice that is no longer owned. `ShareableLookProfileRepository` sanitises against the inventory before anything is
  sent. One view model serves the wardrobe's Profile section and the profile screen's "Frames & banners" sheet.
- **Health-derived rule**: a frame or banner whose source achievement is health-derived is held back from the server
  copy unless that achievement is shared (same rule as the look). The owner keeps the full choice on the device.
- **Server (0024)**: `profiles.equipped_frame_id` / `equipped_banner_id` have no client INSERT/UPDATE privilege (column
  grants). `set_profile_cosmetics(frame_id, banner_id)` (SECURITY DEFINER, `search_path = ''`, authenticated only)
  refuses the whole call unless each id is a frame/banner in the caller's `cosmetic_inventory`. Deleting an inventory
  row clears the stored id. `public_profiles` and `list_friend_connections` expose the ids only to the owner, an
  accepted friend, or someone sharing a circle or group challenge with them, never across a block, never an item no
  longer owned, never a private health-derived one.
- **Where other people's cosmetics render**: friends list and friend sheet (`FriendAvatar`, banner), circle member
  rows and member sheet, circle chat avatars, challenge and circle leaderboards (frame around the member's Milo), clips
  author, "friends right now", the direct-message header and conversation rows. Absent data renders plain.

## Consequences
- Every current frame and banner has a growth source (ADR 0018: growth is derived on the device and the server has no
  function that accepts it), so `cosmetic_inventory` never holds them and `set_profile_cosmetics` refuses them. The
  repository treats that refusal as "not confirmed": the owner still sees the choice (kept on the device), nobody else
  does. Making them visible to others needs a server-checkable source (an achievement-backed reward) or an explicit
  decision to let the server trust a growth claim. That decision is not made here.
- Restoring the owner's device copy when the server holds none means an unequip made on a second device does not clear
  the first device until that device saves its profile again.
