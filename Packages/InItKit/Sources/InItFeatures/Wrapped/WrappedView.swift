import InItCore
import InItDesignSystem
import SwiftUI

/// The Wrapped: a compact story you swipe through, for a week, month or year, for you or a circle.
/// Opened from the recap. Nothing is shared from here; the share flow starts with a preview.
@MainActor
public struct WrappedView: View {
    @State private var viewModel: WrappedViewModel
    @State private var page = 0
    @State private var showsShare = false
    @State private var showsPreferences = false
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(viewModel: WrappedViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        VStack(spacing: Spacing.md) {
            controls
            switch viewModel.loadState {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message):
                EmptyState(
                    systemImage: "wifi.exclamationmark",
                    title: "Couldn't open your Wrapped",
                    message: message,
                    actionTitle: "Try again"
                ) {
                    Task { await viewModel.load() }
                }
            case .loaded:
                story
                dots
                Button { showsShare = true } label: {
                    Label("Share a card", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("wrapped.share")
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.tabBarClearance)
        .background(colors.background)
        .navigationTitle("Wrapped")
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showsPreferences = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Wrapped settings")
                    .accessibilityIdentifier("wrapped.settings")
            }
        }
        .navigationDestination(isPresented: $showsShare) { WrappedSharePreviewView(viewModel: viewModel) }
        .sheet(isPresented: $showsPreferences) {
            NavigationStack { WrappedPreferencesView(viewModel: viewModel) }
        }
        .task { await viewModel.load() }
        .onChange(of: viewModel.period) { page = 0 }
        .onChange(of: viewModel.subject) { page = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.wrapped")
    }

    private var pages: [WrappedStoryPageContent] {
        switch viewModel.subject {
        case .personal: viewModel.report.map(WrappedPages.pages(for:)) ?? []
        case .circle: viewModel.circleReport.map(WrappedPages.pages(for:)) ?? []
        }
    }

    // MARK: Pieces

    private var controls: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Picker("Period", selection: Binding(get: { viewModel.kind }, set: { viewModel.setKind($0) })) {
                    ForEach(WrappedPeriodKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("wrapped.kind")
                Picker("Which", selection: Binding(get: { viewModel.offset }, set: { viewModel.setOffset($0) })) {
                    Text("Last").tag(-1)
                    Text("This").tag(0)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 150)
                .accessibilityIdentifier("wrapped.offset")
            }
            if viewModel.subjects.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.sm) {
                        ForEach(viewModel.subjects) { subject in
                            SelectableChip(subject.title, isSelected: viewModel.subject == subject) { viewModel.setSubject(subject) }
                                .accessibilityIdentifier("wrapped.subject.\(subject.id)")
                        }
                    }
                }
            }
        }
    }

    private var story: some View {
        TabView(selection: $page) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, content in
                WrappedStoryPage(content: content, style: viewModel.miloStyle)
                    .padding(.bottom, Spacing.xs)
                    .tag(index)
                    .accessibilityIdentifier("wrapped.page.\(content.id)")
            }
        }
        #if os(iOS)
        .tabViewStyle(.page(indexDisplayMode: .never))
        #endif
        .accessibilityIdentifier("wrapped.story")
    }

    private var dots: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(0 ..< pages.count, id: \.self) { index in
                Capsule()
                    .fill(index == page ? colors.accent : colors.border)
                    .frame(width: index == page ? Spacing.xl : Spacing.sm, height: Spacing.sm - Spacing.xxs)
                    .animation(Motion.snappy(reduceMotion: reduceMotion), value: page)
            }
        }
        .accessibilityHidden(true)
    }
}

#if os(iOS)
    #Preview("Wrapped") {
        NavigationStack { WrappedView(viewModel: WrappedViewModel(dependencies: .preview, kind: .week)) }.theme(.matcha)
    }
#endif
