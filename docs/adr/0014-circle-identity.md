# 0014 — Circle identity is separate from the living pod

Status: accepted (pending hosted migration approval). Admins may edit name, description and picture (approved by the owner of the project); ownership, visibility, categories, deletion and roles stay owner-only, enforced by a database trigger and policies, not UI alone.

## Context
Circles showed an emoji or an optional uploaded photo. Emoji read as generic and gave communities
no identity of their own. Meanwhile the pea pod in the circle overview is a different thing: it is
drawn from real, authorized members and their own Milos.

## Decision
- `Circle.identity: CircleIdentity?` extends the existing model (no second circle system). Kinds:
  `default` (pea-pod emblem), `image`, `emblem`, `initials`. Emblems, colours and patterns are
  referenced by stable ids from `CircleEmblemCatalog`; unknown ids fall back to defaults.
- Old circles decode unchanged. `Circle.resolvedIdentity` migrates at read time: an existing
  uploaded `avatarURL` is kept, anything else (including every emoji) shows the pea pod. `emoji`
  stays in the struct only so saved data decodes; nothing renders it.
- Artwork is original flat vector code in `InItDesignSystem/Circle`. All of it is free.
- One component, `CircleAvatar`, draws a circle's picture everywhere, with loading, failure
  fallback and a shared decoded-image cache.
- Photos: native picker or camera, crop/reposition, then redrawn to a 512 px JPEG (≤ 300 KB
  target, 2 MB hard limit). Redrawing removes EXIF/GPS. Types are checked by file signature.
- Server (migration 0015, not applied): identity columns on `circles`, private `circle-avatars`
  bucket (2 MB, JPEG/PNG), read allowed only where the circle row is visible, writes only for
  owners/admins, and a trigger limiting admins to name/tagline/identity.
- The picture never replaces the pod, and the pod is not baked into any image.

## Consequences
Hosted rollout needs approval of 0015. Until the Supabase circle repository exists, pictures are
stored through `MediaRepository` (local files in development). Share cards carry the circle
picture through a generic `badge` slot.
