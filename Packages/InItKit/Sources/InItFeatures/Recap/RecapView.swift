import InItCore
import InItDesignSystem
import SwiftUI

/// A recap you can keep or share: what you've actually done, with your Milo.
///
/// What is on screen is exactly what is exported. Pick who it is about (you, or one of your
/// circles) and a shape, look at it, then share. Nothing leaves the app until the share sheet is
/// used.
@MainActor
public struct RecapView: View {
    @State private var viewModel: RecapViewModel
    @Environment(\.colors) private var colors
    @Environment(\.theme) private var theme

    public init(viewModel: RecapViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if viewModel.subjects.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.sm) {
                            ForEach(viewModel.subjects) { subject in
                                SelectableChip(subject.title, isSelected: viewModel.subject == subject) { viewModel.subject = subject }
                                    .accessibilityIdentifier("recap.subject.\(subject.id)")
                            }
                        }
                    }
                }
                if viewModel.isLoaded {
                    preview
                    shapes
                    actions
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(Spacing.xxl)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle("Your recap")
        .inlineTitle()
        .toolbar {
            // Wrapped entry (Phase 5): the story viewer for a week, month or year. Additive hook.
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    WrappedView(viewModel: WrappedViewModel(dependencies: viewModel.dependencies, subject: wrappedSubject))
                } label: {
                    Label("Wrapped", systemImage: "sparkles")
                }
                .accessibilityIdentifier("recap.wrapped")
            }
        }
        .task { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.recap")
    }

    private var wrappedSubject: WrappedViewModel.Subject {
        switch viewModel.subject {
        case .personal: .personal
        case let .circle(circle): .circle(circle.id, name: circle.name)
        }
    }

    /// The card always uses the light brand palette: a shared image shouldn't depend on whether
    /// the sharer happened to be in dark mode.
    private var preview: some View {
        ShareCard(content: viewModel.content, shape: viewModel.shape, palette: theme.light, badge: viewModel.circleBadge)
            .aspectRatio(viewModel.shape.aspectRatio, contentMode: .fit)
            .frame(maxWidth: viewModel.shape == .story ? 250 : .infinity)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recap card. \(ShareCard.spokenSummary(viewModel.content))")
            .accessibilityIdentifier("recap.card")
    }

    private var shapes: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Shape").font(Typography.headline).foregroundStyle(colors.textPrimary)
            HStack(spacing: Spacing.sm) {
                ForEach(ShareCardShape.allCases) { shape in
                    SelectableChip("\(shape.name) \(shape.ratioLabel)", isSelected: viewModel.shape == shape) { viewModel.shape = shape }
                        .accessibilityIdentifier("recap.shape.\(shape.rawValue)")
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        let content = viewModel.content
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if content.isEmpty {
                MiloSays("There's nothing to recap yet. Log a first check-in and this fills in by itself.", state: .encouraging)
            } else {
                #if canImport(UIKit)
                    if let image = ShareCard.render(
                        content: content,
                        shape: viewModel.shape,
                        palette: theme.light,
                        badge: viewModel.circleBadge
                    ) {
                        ShareLink(
                            item: Image(uiImage: image),
                            preview: SharePreview(content.headline, image: Image(uiImage: image))
                        ) {
                            Label("Share this recap", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("recap.share")
                    }
                #endif
            }
            Text(content.pod == nil
                ? "The card shows your own totals and your Milo. Goal names and anything private are left out."
                : "The card shows the circle's totals and your own Milo. Other members' names and Milos are never included.")
                .font(Typography.caption)
                .foregroundStyle(colors.textTertiary)
        }
    }
}

#if os(iOS)
    #Preview("Recap") {
        NavigationStack { RecapView(viewModel: RecapViewModel(dependencies: .preview)) }.theme(.matcha)
    }
#endif
