import InItCore
import InItDesignSystem
import SwiftUI

#if canImport(UIKit)
    import UIKit

    /// The system share sheet, shown only after an image has been made from the preview.
    struct ActivityShareSheet: UIViewControllerRepresentable {
        let image: UIImage

        func makeUIViewController(context _: Context) -> UIActivityViewController {
            UIActivityViewController(activityItems: [image], applicationActivities: nil)
        }

        func updateUIViewController(_: UIActivityViewController, context _: Context) {}
    }

    private struct ExportedImage: Identifiable {
        let id = UUID()
        let image: UIImage
    }
#endif

/// Shows exactly what a card will say before anything is rendered or shared: a live preview, one
/// switch per stat (the sensitive ones start off and say why), then the share sheet.
@MainActor
public struct WrappedSharePreviewView: View {
    private let viewModel: WrappedViewModel
    @State private var shape: ShareCardShape = .story
    @Environment(\.colors) private var colors
    @Environment(\.theme) private var theme
    #if canImport(UIKit)
        @State private var exported: ExportedImage?
    #endif

    public init(viewModel: WrappedViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                preview
                shapes
                toggles
                actions
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle("Preview")
        .inlineTitle()
        .onAppear { viewModel.previewShown() }
        #if canImport(UIKit)
            .sheet(item: $exported) { ActivityShareSheet(image: $0.image).presentationDetents([.medium, .large]) }
        #endif
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("screen.wrapped.preview")
    }

    /// The card always uses the light brand palette: a shared image shouldn't depend on the sharer's appearance.
    @ViewBuilder private var preview: some View {
        if let content = viewModel.cardContent {
            WrappedShareCard(content: content, shape: shape, palette: theme.light)
                .aspectRatio(shape.aspectRatio, contentMode: .fit)
                .frame(maxWidth: shape == .story ? 230 : 300)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Card preview. \(content.spokenSummary)")
                .accessibilityIdentifier("wrapped.preview.card")
        }
    }

    private var shapes: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(ShareCardShape.allCases) { option in
                SelectableChip("\(option.name) \(option.ratioLabel)", isSelected: shape == option) { shape = option }
                    .accessibilityIdentifier("wrapped.shape.\(option.rawValue)")
            }
        }
    }

    private var toggles: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("On the card").font(Typography.headline).foregroundStyle(colors.textPrimary)
            if viewModel.stats.isEmpty {
                Text("There's nothing to add up yet, so the card carries a quiet note and Milo.")
                    .font(Typography.callout).foregroundStyle(colors.textSecondary)
            }
            ForEach(viewModel.stats) { stat in
                row(stat)
            }
        }
    }

    @ViewBuilder
    private func row(_ stat: WrappedStat) -> some View {
        let canToggle = viewModel.selection.canToggle(stat.id)
        HStack(spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(stat
                    .namesCommitments ? "\(stat.label): \(stat.items.map(\.title).joined(separator: ", "))" : "\(stat.value) \(stat.label)")
                    .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = note(for: stat) {
                    Label(note, systemImage: stat.sensitivity == .privateOnly ? "lock.fill" : "heart.fill")
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
            Spacer(minLength: Spacing.sm)
            if canToggle {
                Toggle("", isOn: Binding(get: { viewModel.selection.isIncluded(stat.id) }, set: { viewModel.setIncluded(stat.id, $0) }))
                    .labelsHidden()
                    .accessibilityLabel("Show \(stat.label) on the card")
                    .accessibilityIdentifier("wrapped.toggle.\(stat.id)")
            } else {
                Image(systemName: "lock.fill").foregroundStyle(colors.textTertiary).accessibilityHidden(true)
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private func note(for stat: WrappedStat) -> String? {
        switch stat.sensitivity {
        case .publicSafe: nil
        case .personal: stat.namesCommitments ? "Names your commitments. Off unless you turn it on." : stat.defaultIncluded ? nil : "Kept private by you. Off unless you turn it on."
        case .healthDerived: "From Health. Off unless you turn it on."
        case .privateOnly: "A private reading. It never goes on a card."
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            #if canImport(UIKit)
                Button {
                    if let image = viewModel.exportImage(shape: shape, palette: theme.light) {
                        exported = ExportedImage(image: image)
                    }
                } label: {
                    Label("Share this card", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(!viewModel.gate.canExport)
                .accessibilityIdentifier("wrapped.export")
            #endif
            Text("The card shows only what's switched on above. Nothing leaves the app until you pick where it goes.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }
}
