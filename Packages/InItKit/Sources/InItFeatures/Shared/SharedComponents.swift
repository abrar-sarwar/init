import InItCore
import InItDesignSystem
import InItFixtures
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
    /// Where the commitment stands on the goal's own calendar: complete for the period, a rest
    /// day, when the next one opens. `nil` where only the amounts are known.
    public var commitment: CommitmentStatus?
    public var id: GoalID {
        goal.id
    }

    public init(goal: Goal, snapshot: ProgressSnapshot, commitment: CommitmentStatus? = nil) {
        self.goal = goal
        self.snapshot = snapshot
        self.commitment = commitment
    }

    /// Nothing is asked of this goal right now: a scheduled rest day, or outside its dates.
    public var isResting: Bool {
        switch commitment?.state {
        case .restDay, .notStarted, .ended: true
        case .open, .partial, .complete, nil: false
        }
    }
}

public struct GoalCard: View {
    private let item: GoalProgressItem
    private let trailing: AnyView?
    private let opensGoal: Bool
    @Environment(\.colors) private var colors

    /// The moment the row is being shown at, for "Next: tomorrow". Rows built without one say when by date.
    private let now: Date?

    public init(_ item: GoalProgressItem, trailing: AnyView? = nil, now: Date? = nil, opensGoal: Bool = false) {
        self.item = item
        self.trailing = trailing
        self.now = now
        self.opensGoal = opensGoal
    }

    /// "Completed for today", "Rest day": what replaces the bare period name once there is more to say.
    private var commitmentLine: String? {
        item.commitment.flatMap(CommitmentFormatter.headline)
    }

    /// "Next: tomorrow", once the commitment is answered or resting.
    private var nextLine: String? {
        guard let commitment = item.commitment, let now else { return nil }
        var calendar = Calendar.autoupdatingCurrent
        if let zone = item.goal.schedule?.timeZone {
            calendar.timeZone = zone
        }
        return CommitmentFormatter.next(commitment, now: now, calendar: calendar)
    }

    private var isDone: Bool {
        item.snapshot.isComplete
    }

    /// A done/not-done goal has no amount to chart; everything else gets a slim bar.
    private var showsBar: Bool {
        item.goal.target.metric != .completion
    }

    /// Where automatic progress comes from, when the goal has a source connected.
    private var source: TrackingSource? {
        guard item.goal.tracking == .automaticWhenAuthorized, let id = item.goal.trackingSource else { return nil }
        return TrackingSource.source(id)
    }

    public var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            if opensGoal {
                NavigationLink(value: item.goal) {
                    details.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.goal.\(item.goal.id.rawValue.uuidString)")
            } else {
                details
            }
            if let trailing {
                trailing
            } else if isDone {
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(colors.textOnSelected)
                    .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                    .background(colors.selected, in: Circle())
                    .accessibilityLabel("Done")
            }
        }
        .padding(Spacing.md)
        .background(isDone ? colors.backgroundSoft : colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay {
            if !isDone {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var details: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            IconBadge(systemImage: item.goal.category.symbolName, tint: item.goal.category.badgeTint, isSelected: isDone)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(item.goal.title)
                    .font(Typography.headline)
                    .foregroundStyle(colors.textPrimary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsBar {
                    ProgressBar(progress: item.snapshot.completionFraction)
                }
                FlowLayout(spacing: Spacing.sm) {
                    // "Completed for today" already says a yes/no goal is done; "Done" beside it would say it twice.
                    if item.goal.target.metric != .completion || commitmentLine == nil {
                        Text(ProgressFormatter.summary(item.snapshot, metric: item.goal.target.metric))
                            .font(Typography.numeralSmall)
                            .foregroundStyle(colors.textPrimary)
                    }
                    Text(commitmentLine ?? ProgressFormatter.cadence(item.goal.target.cadence))
                        .font(Typography.footnote)
                        .foregroundStyle(item.commitment?.isComplete == true ? colors.success : colors.textSecondary)
                        .accessibilityIdentifier("goal.commitment")
                    if let nextLine {
                        Text(nextLine).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            .accessibilityIdentifier("goal.next")
                    }
                    if let streak = ProgressFormatter.streak(item.snapshot.currentStreak) {
                        Label(streak, systemImage: "flame.fill").font(Typography.caption).foregroundStyle(colors.warning)
                    }
                    if let source {
                        Label(source.title, systemImage: source.symbolName).font(Typography.caption).foregroundStyle(colors.info)
                    }
                }
            }
        }
    }
}

extension InItCore.Circle {
    var isDevelopmentExample: Bool {
        DevelopmentFixtures.discoverableCircles.contains { $0.id == id } ||
            DevelopmentFixtures.memberCircles.contains { $0.id == id }
    }
}

/// A circle shown the way the brand describes it: its members' Milos together in a pod.
/// The pod here is static (it sits in lists); the circle's own screen has the lively one.
public struct CirclePodCard: View {
    private let circle: InItCore.Circle
    private let pod: PodAssembler.Pod?
    private let caption: String?
    private let reason: String?
    private let isMember: Bool
    @Environment(\.colors) private var colors

    /// - Parameters:
    ///   - pod: `nil` while it loads; a closed pod is drawn meanwhile.
    ///   - reason: why this circle is being recommended, in plain words.
    public init(circle: InItCore.Circle, pod: PodAssembler.Pod?, caption: String? = nil, reason: String? = nil, isMember: Bool = true) {
        self.circle = circle
        self.pod = pod
        self.caption = caption
        self.reason = reason
        self.isMember = isMember
    }

    private var style: PodStyle {
        pod?.style ?? PodStyle.resolve(id: circle.podStyleID, themeID: circle.themeID)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .top, spacing: Spacing.md) {
                if let photo = circle.avatarURL {
                    Avatar(initials: String(circle.name.prefix(2)).uppercased(), url: photo, size: Size.miloRow)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(circle.name).font(Typography.title3).foregroundStyle(colors.textPrimary)
                        .multilineTextAlignment(.leading)
                    if let tagline = circle.tagline {
                        Text(tagline).font(Typography.footnote).foregroundStyle(colors.textSecondary).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
            }
            PodView(
                members: pod?.members() ?? [],
                overflow: pod?.roster.overflow ?? 0,
                style: style,
                isClosed: pod?.isClosed ?? true,
                animated: false,
                width: 250,
                maximumPeaSize: 54,
                decorationID: pod?.decorationID ?? circle.podDecorationID
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xs)
            FlowLayout(spacing: Spacing.xs) {
                Chip("\(circle.memberCount.formatted()) \(circle.memberCount == 1 ? "member" : "members")", systemImage: "person.2")
                VisibilityChip(circle.visibility)
                if isMember {
                    Chip("Joined", systemImage: "checkmark", tone: .selected)
                }
                if circle.isDevelopmentExample {
                    Chip("Development example", systemImage: "theatermasks", tone: .warning)
                } else if circle.isOfficial {
                    Chip("Official", systemImage: "checkmark.seal", tone: .info)
                }
                ForEach(circle.focusCategories.prefix(2)) { Chip($0.displayName, systemImage: $0.symbolName) }
            }
            if let caption {
                Text(caption).font(Typography.subheadline).foregroundStyle(colors.textPrimary).multilineTextAlignment(.leading)
            }
            if let reason {
                Label(reason, systemImage: "leaf").font(Typography.caption).foregroundStyle(colors.accentStrong)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        // One element for VoiceOver: name, tagline, who is in the pod (the pod describes itself in
        // words), then the facts underneath.
        .accessibilityElement(children: .combine)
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
        HStack(spacing: Spacing.md) {
            // The circle's own picture if it has one; otherwise its pod, shut.
            if let url = circle.avatarURL {
                RemoteImage(url: url).frame(width: 56, height: 56).clipShape(Circle())
            } else {
                PodView(
                    members: [],
                    style: PodStyle.resolve(id: circle.podStyleID, themeID: circle.themeID),
                    isClosed: true,
                    animated: false,
                    width: 64
                )
                .frame(width: 64, height: 56)
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(circle.name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    .multilineTextAlignment(.leading)
                if let tagline = circle.tagline {
                    Text(tagline).font(Typography.footnote).foregroundStyle(colors.textSecondary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                FlowLayout(spacing: Spacing.xs) {
                    VisibilityChip(circle.visibility)
                    Chip("\(circle.memberCount.formatted()) \(circle.memberCount == 1 ? "member" : "members")", systemImage: "person.2")
                    if isMember {
                        Chip("Joined", systemImage: "checkmark", tone: .selected)
                    }
                    if circle.isOfficial {
                        Chip("Official", systemImage: "checkmark.seal", tone: .info)
                    }
                }
                if let reason {
                    Label(reason, systemImage: "leaf").font(Typography.caption).foregroundStyle(colors.accentStrong)
                        .padding(.top, Spacing.xxs)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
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
