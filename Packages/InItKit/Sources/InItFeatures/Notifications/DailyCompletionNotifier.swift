import Foundation
import InItCore

/// "All done for today": a Level 3 moment the first time every daily commitment scheduled today is complete. Only with
/// two or more (one finished goal already gets its own celebration), once a day, and only from real completions.
@MainActor
struct DailyCompletionNotifier {
    let dependencies: AppDependencies

    func check() async {
        let me = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        let commitments = dependencies.engine.commitments
        let goals = await ((try? dependencies.goals.goals(ownedBy: me)) ?? []).filter { goal in
            !goal.isArchived && !goal.target.isLimit && goal.target.cadence == .daily && commitments.isScheduled(goal, on: now)
        }
        guard goals.count >= 2 else { return }
        for goal in goals {
            let entries = await (try? dependencies.goals.entries(for: goal.id)) ?? []
            let key = commitments.period(for: goal, containing: now).key
            guard commitments.completions(for: goal, entries: entries, asOf: now).contains(where: { $0.periodKey == key }) else {
                return
            }
        }
        let day = CommitmentCalendar.dayKey(now, Calendar.current)
        await NotificationEventBridge.shared.presentInApp(InItNotification(
            kind: .achievement,
            title: NotificationVoice.line(for: .allDoneToday, seed: day),
            body: "Every commitment for today, done. \(NotificationVoice.line(for: .habitForming, seed: day))",
            artwork: .milo(.cheering),
            destination: .today,
            createdAt: now,
            dedupeKey: "all-done|\(me)|\(day)"
        ))
    }
}
