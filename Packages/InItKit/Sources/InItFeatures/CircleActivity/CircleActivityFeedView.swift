import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// A circle's activity: accomplishments and arrivals, with five small reactions. No numbers about anyone's
/// body, no counts of "who did most". Entry point for integration: push it from a circle's detail screen.
public struct CircleActivityFeedView: View {
    @State private var model: CircleActivityFeedViewModel
    @State private var showingSettings = false
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(circleID: CircleID, dependencies: AppDependencies) {
        _model = State(initialValue: CircleActivityFeedViewModel(circleID: circleID, dependencies: dependencies))
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.md) {
                if let notice = model.notice {
                    NoticeBanner(notice, kind: .info)
                }
                switch model.state {
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity).padding(.top, Spacing.xxl)
                case let .failed(message):
                    EmptyState(systemImage: "bubble.left.and.bubble.right", title: "Nothing to show", message: message)
                case let .loaded(items):
                    if items.isEmpty {
                        EmptyState(
                            systemImage: "leaf", title: "It's quiet here",
                            message: "When someone keeps a commitment or the circle hits a milestone, it shows up here."
                        )
                    }
                    ForEach(items) { item in
                        entry(item)
                    }
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle("Activity")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingSettings = true } label: { Image(systemName: "bell") }
                        .accessibilityLabel("Notification settings")
                }
            }
            .sheet(isPresented: $showingSettings) {
                CircleNotificationSettingsView(model: model)
            }
            .task {
                await model.load()
                await model.markRead()
            }
            .accessibilityIdentifier("circleActivity.feed")
    }

    private func entry(_ item: ActivityFeedItem) -> some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .top, spacing: Spacing.md) {
                    Image(systemName: CircleActivityText.symbol(for: item.event.kind))
                        .font(Typography.title3).foregroundStyle(colors.accentStrong).frame(width: Size.iconBadge)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(CircleActivityText.sentence(for: item, viewer: model.viewerID))
                            .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        Text(item.event.occurredAt, style: .relative).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                if item.event.actorID != model.viewerID {
                    reactions(item)
                }
            }
        }
    }

    private func reactions(_ item: ActivityFeedItem) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(ReactionKind.allCases) { kind in
                let mine = item.viewerReactions.contains(kind)
                let count = item.reactionCounts[kind] ?? 0
                Button {
                    Task { await model.toggle(kind, on: item) }
                } label: {
                    HStack(spacing: Spacing.xxs) {
                        InItSymbol(kind.icon, tone: .inherited)
                        if count > 0 {
                            Text("\(count)").font(Typography.numeralSmall)
                        }
                    }
                    .padding(.horizontal, Spacing.sm)
                    .frame(minWidth: Size.minimumTouchTarget, minHeight: Size.minimumTouchTarget)
                    .background(mine ? colors.selected : colors.surfaceTinted, in: Capsule())
                    .foregroundStyle(mine ? colors.textOnSelected : colors.textPrimary)
                }
                .buttonStyle(.plain)
                .animation(Motion.snappy(reduceMotion: reduceMotion), value: mine)
                .accessibilityLabel("\(kind.accessibilityLabel)\(count > 0 ? ", \(count)" : "")")
                .accessibilityAddTraits(mine ? .isSelected : [])
            }
        }
    }
}

/// How loud a circle may be, and which kinds of entries the person sees or shares. Quiet by default.
public struct CircleNotificationSettingsView: View {
    let model: CircleActivityFeedViewModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(model: CircleActivityFeedViewModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Notifications from this circle") {
                    Picker(
                        "Notify me about",
                        selection: Binding(get: { model.preference.level }, set: { level in Task { await model.setLevel(level) } })
                    ) {
                        ForEach(NotificationLevel.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Show in the feed") {
                    ForEach(CircleActivityKind.allCases) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { !model.preference.hiddenKinds.contains(kind) },
                            set: { shown in Task { await model.setKind(kind, shown: shown) } }
                        ))
                    }
                }
                Section {
                    ForEach(CircleActivityKind.allCases.filter { !$0.isAboutTheCircle }) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { model.preference.shares(kind) },
                            set: { shared in Task { await model.setSharing(kind, shared: shared) } }
                        ))
                    }
                } header: {
                    Text("Share with the circle")
                } footer: {
                    Text("Only the fact that it happened is shared. Never numbers about your body or health.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.background)
            .navigationTitle("Circle activity")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

#if os(iOS)
    #Preview("Feed") {
        NavigationStack {
            CircleActivityFeedView(circleID: DevelopmentFixtures.commitmentCircle.id, dependencies: .preview)
        }
        .theme(.matcha)
    }
#endif
