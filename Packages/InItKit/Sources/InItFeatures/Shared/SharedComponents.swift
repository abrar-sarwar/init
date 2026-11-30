import InItCore
import InItDesignSystem
import SwiftUI

/// Shows how an entry was corroborated. Tone never implies judgement.
public struct EvidenceBadge: View {
    private let classification: EvidenceClassification

    public init(_ classification: EvidenceClassification) {
        self.classification = classification
    }

    public var body: some View {
        Chip(classification.displayName, systemImage: symbol, tone: tone)
            .accessibilityLabel("Evidence: \(classification.displayName)")
    }

    private var symbol: String {
        switch classification {
        case .deviceCorroborated: "applewatch"
        case .attendanceDetected: "mappin.and.ellipse"
        case .inferred: "wand.and.stars"
        case .selfReported: "hand.raised"
        case .unconfirmed: "clock"
        }
    }

    private var tone: Chip.Tone {
        switch classification {
        case .deviceCorroborated: .success
        case .inferred, .attendanceDetected: .info
        case .selfReported, .unconfirmed: .neutral
        }
    }
}

public struct VisibilityChip: View {
    private let title: String
    private let symbol: String

    public init(_ visibility: GoalVisibility) {
        title = visibility.displayName
        symbol = switch visibility {
        case .private: "lock"
        case .circles: "person.2"
        case .public: "globe"
        }
    }

    public init(_ visibility: CircleVisibility) {
        title = visibility.displayName
        symbol = visibility.symbol
    }

    public var body: some View {
        Chip(title, systemImage: symbol)
    }
}

/// A goal with its computed progress, ready for display.
public struct GoalProgressItem: Identifiable, Sendable, Hashable {
    public let goal: Goal
    public let snapshot: ProgressSnapshot
    public var id: GoalID {
        goal.id
    }

    public init(goal: Goal, snapshot: ProgressSnapshot) {
        self.goal = goal
        self.snapshot = snapshot
    }
}

public struct GoalCard: View {
    private let item: GoalProgressItem
    private let trailing: AnyView?
    @Environment(\.colors) private var colors

    public init(_ item: GoalProgressItem, trailing: AnyView? = nil) {
        self.item = item
        self.trailing = trailing
    }

    public var body: some View {
        Card {
            HStack(alignment: .top, spacing: Spacing.lg) {
                ProgressRing(progress: item.snapshot.completionFraction)
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text(item.goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(ProgressFormatter.summary(item.snapshot, metric: item.goal.target.metric))
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                    HStack(spacing: Spacing.xs) {
                        Chip(item.goal.category.displayName, systemImage: item.goal.category.symbolName)
                        Chip(ProgressFormatter.cadence(item.goal.target.cadence))
                        if let streak = ProgressFormatter.streak(item.snapshot.currentStreak) {
                            Chip(streak, systemImage: "flame", tone: .warning)
                        }
                    }
                    if !item.snapshot.evidenceBreakdown.isEmpty {
                        HStack(spacing: Spacing.xs) {
                            ForEach(item.snapshot.evidenceBreakdown.keys.sorted(by: >), id: \.self) { EvidenceBadge($0) }
                        }
                    }
                }
                if let trailing {
                    Spacer(minLength: Spacing.xs)
                    trailing
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

public struct CircleRow: View {
    private let circle: InItCore.Circle
    private let isMember: Bool
    private let reason: String?
    @Environment(\.colors) private var colors

    public init(_ circle: InItCore.Circle, isMember: Bool = false, reason: String? = nil) {
        self.circle = circle
        self.isMember = isMember
        self.reason = reason
    }

    public var body: some View {
        Card(padding: Spacing.md) {
            HStack(spacing: Spacing.md) {
                ZStack {
                    if let url = circle.avatarURL {
                        RemoteImage(url: url).frame(width: 48, height: 48).clipShape(Circle())
                    } else {
                        Circle().fill(colors.accentSoft).frame(width: 48, height: 48)
                        Text(circle.emoji ?? String(circle.name.prefix(1))).font(.title3)
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(circle.name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    if let tagline = circle.tagline {
                        Text(tagline).font(Typography.footnote).foregroundStyle(colors.textSecondary).lineLimit(2)
                    }
                    FlowLayout(spacing: Spacing.xs) {
                        VisibilityChip(circle.visibility)
                        Chip("\(circle.memberCount.formatted()) members", systemImage: "person.2")
                        if isMember {
                            Chip("Joined", systemImage: "checkmark", tone: .success)
                        }
                        if circle.isOfficial {
                            Chip("Official", systemImage: "checkmark.seal", tone: .info)
                        }
                    }
                    if let reason {
                        Label(reason, systemImage: "sparkles").font(Typography.caption).foregroundStyle(colors.accentStrong)
                            .padding(.top, Spacing.xxs)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(colors.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Standard screen chrome: themed background, scroll view, large title.
public struct Screen<Content: View>: View {
    private let title: String
    private let tab: AppTab
    private let content: Content
    @Environment(\.colors) private var colors

    public init(_ title: String, tab: AppTab, @ViewBuilder content: () -> Content) {
        self.title = title
        self.tab = tab
        self.content = content()
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    content
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .scrollContentBackground(.hidden)
            .navigationTitle(title)
            .largeTitleIfAvailable()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(tab.accessibilityIdentifier)
    }
}

extension View {
    func largeTitleIfAvailable() -> some View {
        #if os(iOS)
            navigationBarTitleDisplayMode(.large)
        #else
            self
        #endif
    }
}

/// A card describing functionality planned for a later phase. Honest about what is not built yet.
public struct ComingSoonCard: View {
    private let systemImage: String
    private let title: String
    private let detail: String
    @Environment(\.colors) private var colors

    public init(systemImage: String, title: String, detail: String) {
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
    }

    public var body: some View {
        Card(tinted: true) {
            HStack(alignment: .top, spacing: Spacing.md) {
                Image(systemName: systemImage).font(.title2).foregroundStyle(colors.accentStrong).frame(width: 32)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                        Chip("Coming soon", tone: .info)
                    }
                    Text(detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Renders a `LoadState`, delegating the loaded case to the caller.
public struct LoadStateView<Value: Sendable, Content: View>: View {
    private let state: LoadState<Value>
    private let retry: () async -> Void
    private let content: (Value) -> Content

    public init(_ state: LoadState<Value>, retry: @escaping () async -> Void, @ViewBuilder content: @escaping (Value) -> Content) {
        self.state = state
        self.retry = retry
        self.content = content
    }

    public var body: some View {
        switch state {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity).padding(Spacing.xl)
        case let .failed(message):
            EmptyState(systemImage: "wifi.exclamationmark", title: "Something went wrong", message: message, actionTitle: "Try again") {
                Task { await retry() }
            }
        case let .loaded(value):
            content(value)
        }
    }
}
