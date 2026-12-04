# InIt AI: roadmap

## Done (this branch)

Phase 1 infrastructure, Phase 2 Milo intelligence (chat, daily check-in, memory foundation, consent, fallback),
Phase 3 intelligent goals (natural-language drafts, validation against the domain and tracking registry, edit or
confirm, deterministic adaptive accountability with confirmation). See `evaluation-results.md` for what is verified.

## Next, in order

1. **Unblock real use**: legal reading of Gemini consumer/age terms; age gate; privacy policy and App Store labels;
   live evaluation with a paid key; apply 0031 to the hosted project with approval.
2. **Conversation persistence across launches** (encrypted local store, per account, wiped on sign-out). Today the
   conversation survives tab switches, not app restarts.
3. **Memory editing** and `memory.extract` (proposals from conversation, always approved by the person).
4. **`goals.explain_progress` / `milo.progress_feedback`**: model phrasing over `CommitmentCalendar` summaries.
5. **Localised crisis resources** by region.

## Phase 4: social intelligence (prepared, not built)

Principle: authorization is never the model's decision. Pipeline:
1. Deterministic candidates from `GoalMatchingEngine` / `goal_discovery` (ADR 0030): only goals whose owners set
   `matchingConsent = .allowed`, not blocked either way, not private, circle/friend scope respected.
2. Inexpensive semantic similarity on **derived goal signals** (category, activity taxonomy, cadence), first with the
   existing `ActivityTaxonomy`; embeddings only if that proves insufficient, computed on goal titles the owner made
   discoverable, stored per goal, never raw profiles.
3. The model only phrases a suggestion for an already-authorized match ("Looks like you and a friend are both working
   on running…"), with `circles.suggest_challenge` producing a draft that goes through the existing challenge editor.
Tasks to register then: `circles.match_goals` (likely no model call at all), `circles.suggest_challenge`.

## Phase 5: advanced intelligence (architecture notes)

- **Focus**: `focus.generate_plan` returns `[{label, minutes}]` validated against `FocusTimer` limits; the timer stays
  deterministic and offline; plans are proposals the person starts. `focus.session_summary` reads only the finished
  session's numbers.
- **Personalized notifications**: generated in a daily batch, cached, deterministic schedule; never per-notification
  calls; respects existing notification preferences.
- **Achievements, weekly/monthly summaries**: phrasing over `Wrapped`/`CommitmentCalendar` aggregates, cached per period.
- **Proactive recommendations**: only from deterministic triggers (adjustments, restarts), rate-limited per person.
- **On-device intelligence**: Apple's on-device foundation models behind `AIGatewayClient` (a third implementation)
  for chat phrasing without network; would also allow Health-derived context to stay on the device.
- **Additional providers**: `provider-interface.md`.
