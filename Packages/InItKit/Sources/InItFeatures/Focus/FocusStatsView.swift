import InItCore
import InItDesignSystem
import SwiftUI

/// "Your Focus Wrapped": a weekly or monthly picture of how someone spent their focus time, shareable as an image. It reads
/// the person's own sessions and says what they did. It never claims to measure concentration or productivity.
@MainActor
struct FocusStatsView: View {
    let stats: FocusStats?
    let dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @State private var names: [UserID: String] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if let stats, stats.sessionCount > 0 {
                        FocusWrappedCard(stats: stats, partnerName: stats.partners.first.flatMap { names[$0.userID] })
                        ShareLink(item: summary(stats)) {
                            Label("Share my week", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("focus.stats.share")
                        Text(
                            "Based on the sessions you started. InIt can't tell how well you concentrated, only how long you stayed in a session."
                        )
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                    } else {
                        EmptyState(
                            .emptyPod, title: "Your first session starts the story.",
                            message: "Focus once and this page fills with your week."
                        )
                    }
                }
                .padding(Spacing.screenMargin)
            }
            .background(colors.background)
            .navigationTitle("Focus Wrapped")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("focus.stats.done") }
            }
            .task {
                guard let id = stats?.partners.first?.userID,
                      let profiles = try? await dependencies.profiles.profiles(for: [id]) else { return }
                names = Dictionary(profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
            }
        }
        .accessibilityIdentifier("screen.focusStats")
    }

    private func summary(_ stats: FocusStats) -> String {
        "My focus on InIt this week: \(FocusStatsBuilder.duration(stats.weekSeconds)) in \(stats.sessionCount) sessions. We're in it together."
    }
}

struct FocusWrappedCard: View {
    let stats: FocusStats
    let partnerName: String?
    @Environment(\.colors) private var colors

    private var weekdayName: String? {
        stats.mostFocusedWeekday.map { Calendar.current.weekdaySymbols[($0 - 1) % 7] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("YOUR FOCUS").font(Typography.label).tracking(1.4).foregroundStyle(colors.textSecondary)
            Text(FocusStatsBuilder.duration(stats.weekSeconds)).font(.system(size: 54, weight: .heavy, design: .rounded))
                .foregroundStyle(colors.accentStrong)
            Text("focused this week").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            FocusWeekBars(values: stats.lastSevenDays).frame(height: 44)
            Divider()
            fact("\(stats.sessionCount)", stats.sessionCount == 1 ? "completed session" : "completed sessions")
            if stats.sharedSeconds > 0 {
                fact(FocusStatsBuilder.duration(stats.sharedSeconds), "with friends")
            }
            if let weekdayName {
                fact(weekdayName, "your most focused day")
            }
            if stats.longestSeconds > 0 {
                fact(FocusStatsBuilder.duration(stats.longestSeconds), "longest session")
            }
            if let hour = stats.usualStartHour {
                fact(hourText(hour), "when you usually start")
            }
            if let env = stats.favouriteEnvironment {
                fact(env.title, "favourite scene")
            }
            if let partnerName, let top = stats.partners.first {
                fact(
                    partnerName,
                    "\(top.sessions) \(top.sessions == 1 ? "session" : "sessions") together"
                )
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("focus.wrapped.card")
    }

    private func fact(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text(value).font(Typography.title3).foregroundStyle(colors.textPrimary)
            Text(label).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
        }
    }

    private func hourText(_ hour: Int) -> String {
        let h = hour % 12 == 0 ? 12 : hour % 12
        return "around \(h) \(hour < 12 ? "am" : "pm")"
    }
}
