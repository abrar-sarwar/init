# Product requirements

The complete specification is `docs/MASTER_SPEC.md` (founder's master product specification and
autonomous development directive). This file is the short form plus the approved decisions.

## Founder decisions (approved 2026-11-29)

- Name **InIt**, brand styling `init`, tagline "We're in it together", companion **Milo**.
- Free consumer app. Revenue from optional sponsored challenges only. No subscriptions, no paid
  customization, no core features behind paywalls.
- Native iOS first. Audience: Gen Z and young adults, with age and safety controls.
- Provisional palette (soft matcha, cream, white, dark forest) is **approved for engineering**.
  Final branding, app icon and mascot are future founder approvals before public release and must
  not block ordinary work. The icon should eventually be a recognizable product identity, not the word.

## Vision

InIt helps people accomplish personal goals alongside friends and communities. Pursue goals
independently, create private circles, discover public communities, track progress automatically
where supported and authorized, receive personalised guidance from Milo, and take part in optional
sponsored challenges. Tagline: **We're in it together.**

The product is not fitness-only. Education, hobbies, career, finance, fitness, habit reduction,
creative pursuits and other ambitions are first-class (`GoalCategory`).

## Core requirements and where they land

| Requirement | Domain support today | Delivery phase |
|---|---|---|
| Universal goal creation and progression | `Goal`, `GoalTarget` (count/duration/quantity/completion × daily/weekly/total), `ProgressionEngine` | 01 |
| Automatic tracking where supported and authorized | `TrackingPreference`, `ProgressSource` | 04 |
| Manual check-ins when automatic is unavailable | `ProgressEntry(source: .manual)` | 01 |
| Evidence classification (device / inferred / self-reported / unconfirmed) | `EvidenceClassification`, shown by `EvidenceBadge` | 00 |
| Private, public and request-only circles | `CircleVisibility` | 02 |
| Community matchmaking for users without friends | pgvector + Core ML later | 06 |
| Group messaging, announcements, message of the day | `Circle.messageOfTheDay` | 03 |
| Configurable leaderboards for appropriate goals | — | 05 |
| Collective and individual progression | `CollectiveSnapshot` | 02 |
| Customisable profiles, pictures, banners, bios, themes | `UserProfile`, `Theme` as data | 03 |
| Milo: animated AI companion, guidance, goal creation, analysis | `MiloGuidanceProviding` (advisory only), placeholder avatar | 06 |
| Free Milo customisation and achievement unlocks | — | 07 |
| Vertical short-form video linked to goals/challenges/communities | — | 08 |
| Optional sponsored challenges (primary revenue) | — | 09 |
| No consumer subscriptions or paywalls | Product rule; no StoreKit dependency | always |

## Non-negotiables

- Sensitive goals (finance, habit reduction, wellness) default to private. All goals default to
  private; sharing is an explicit act.
- Missing or weak evidence is never shown or interpreted as dishonesty.
- Milo's output is advisory. Only the user creates or changes goals or records progress.
- Health and location permissions are optional and purpose-specific. Raw location histories are
  never shared with circles or sponsors. Health data is never used for advertising or targeting.
- Public content will ship with reporting, blocking and moderation before it is enabled.

## Visual direction

Clean, expressive, modern consumer social. Provisional palette: soft matcha green, cream, white,
dark forest text. Branding is not final: everything is a semantic token so a rebrand is a palette
change. Light and dark appearance, Dynamic Type, reduced motion and future user themes are supported
from day one. Milo will be a cute, rounded, expressive mascot (Rive); today it is a replaceable
placeholder.
