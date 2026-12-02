import Foundation
import InItCore

extension AchievementEventPublisher {
    /// A circle the person is in earned something. The circle's own unlock is the server's; this gives the people who were
    /// part of it their personal credit, through the same one door and the same rules as every other achievement: the
    /// "First one together" commitment counts as a completed commitment shared with the circle ("Growing Together", "Better
    /// Together") and, for a Together commitment, as a collective challenge finished ("Pod Power"). It never duplicates a rule:
    /// it only hands over a normalized fact, keyed by the commitment, so sending it twice is one fact. A member who did not
    /// keep a day of that commitment gets nothing from it.
    public func circleAchievementUnlocked(_ unlock: CircleAchievementUnlock) async {
        guard unlock.achievementID == .circleFirstCommitment, let commitmentID = unlock.commitmentID else { return }
        let viewer = dependencies.currentUserID
        guard let snapshot = try? await dependencies.groupCommitments.snapshot(commitmentID, viewer: viewer),
              let me = snapshot.viewerParticipation(viewer), me.hasCounted,
              snapshot.contributions.contains(where: {
                  $0.userID == viewer && CommitmentEngine.isKept($0, participation: me, commitment: snapshot.commitment)
              })
        else { return }
        let day = DayKey(unlock.unlockedAt, calendar: dependencies.engine.calendar)
        var events: [AchievementEvent] = [
            .commitmentCompleted(
                goalID: GoalID(commitmentID.rawValue), periodKey: "circle-\(unlock.circleID)", at: unlock.unlockedAt, dayKey: day,
                circleID: unlock.circleID, scheduledDaily: false, beforeNineAM: false
            ),
        ]
        if snapshot.commitment.mode == .together {
            events.append(.challengeCompleted(challengeID: commitmentID.description, collective: true, at: unlock.unlockedAt))
        }
        await publish(events, celebrate: false)
    }
}
