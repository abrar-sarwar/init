import Foundation

/// How a commitment's progress is about to be used in a shared setting.
public enum ShareUse: Sendable, Hashable {
    /// Added into a total the whole group works toward (a together challenge, a shared goal).
    case sharedTotal
    /// Set against other people's: a ranking, a leaderboard, a "who is ahead" order, or any view
    /// that shows each person's own number next to the others'.
    case individualRanking
    /// Only that a commitment was met (a tick), never the number behind it.
    case completionTick
}

/// The one place that decides whether a commitment may take part in something shared.
///
/// Every path that totals, ranks or counts progress for a group (challenge scoring, circle boards,
/// the leaderboard, shared goals) asks here, so the rules below cannot drift apart:
///
/// - A commitment filled in by hand has no automatic source. The person typed every number and
///   chose to bring it, so joining is the consent, and it counts as before.
/// - A commitment filled in automatically needs the person's explicit "share this commitment's
///   progress" consent (`Goal.sharesProgress`, off until they turn it on) for any shared use at all.
/// - `personalOnly` sources never feed a shared total or a ranking, whatever the consent says.
///   Consent can allow a done / not-done tick at most.
/// - `collectiveOnly` sources may feed a shared total or a tick, never an individual ranking.
/// - `competitiveEligible` sources may be used anywhere once consent is given.
///
/// Raw Health samples are not part of any of this: only derived progress entries are ever considered,
/// and nothing in the Supabase layer carries a tracking event.
public enum SharingPolicy {
    public static func mayContribute(source: TrackingSourceID?, consent: Bool, to use: ShareUse) -> Bool {
        guard let source else { return true }
        guard consent else { return false }
        switch (TrackingRegistry.sharing(of: source), use) {
        case (.competitiveEligible, _): return true
        case (.collectiveOnly, .individualRanking): return false
        case (.collectiveOnly, _): return true
        case (.personalOnly, .completionTick): return true
        case (.personalOnly, _): return false
        }
    }

    /// The automatic source feeding `goal`, or `nil` when progress is entered by hand.
    public static func automaticSource(of goal: Goal) -> TrackingSourceID? {
        guard goal.tracking == .automaticWhenAuthorized else { return nil }
        if let source = goal.trackingSource {
            return source
        }
        // Step goals from before sources could be chosen are filled from Health too.
        return StepGoal.isTrackable(goal) ? .healthSteps : nil
    }

    public static func mayContribute(_ goal: Goal, to use: ShareUse) -> Bool {
        // A ceiling is kept by doing less, so it can't be added up or ranked as if more were better.
        guard !goal.target.isLimit else { return false }
        return mayContribute(source: automaticSource(of: goal), consent: goal.sharesProgress, to: use)
    }

    public static func mayContribute(_ commitment: ChallengeCommitment, to use: ShareUse) -> Bool {
        !commitment.isLimit && mayContribute(source: commitment.trackingSource, consent: commitment.sharesProgress, to: use)
    }

    /// Why a commitment can't be used for `use`, in the words the person sees. `nil` when it can.
    public static func explanation(for goal: Goal, use: ShareUse) -> String? {
        guard !mayContribute(goal, to: use), let source = automaticSource(of: goal) else { return nil }
        if !goal.sharesProgress {
            return "This commitment fills in automatically. Turn on \"Share this commitment's progress\" to bring it to a group."
        }
        switch TrackingRegistry.sharing(of: source) {
        case .personalOnly: return "This reading stays private to you. A group can't count it or rank it."
        case .collectiveOnly: return "This can add to a shared total, but it can't be used in a ranking."
        case .competitiveEligible: return nil
        }
    }
}
