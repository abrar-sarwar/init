import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct ProfileView: View {
    @State private var viewModel: ProfileViewModel
    @Environment(\.colors) private var colors

    public init(viewModel: ProfileViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        Screen("Profile", tab: .profile) {
            LoadStateView(viewModel.state, retry: viewModel.load) { content in
                header(content)
                stats(content)
            }
            SectionHeader("Settings")
            Card(padding: 0) {
                VStack(spacing: 0) {
                    SettingsRow(systemImage: "paintpalette", title: "Appearance & theme", detail: "Matcha")
                    Divider().padding(.leading, Spacing.xxxl)
                    SettingsRow(systemImage: "lock.shield", title: "Privacy", detail: "Goals private by default")
                    Divider().padding(.leading, Spacing.xxxl)
                    SettingsRow(systemImage: "bell", title: "Notifications", detail: "Off")
                    Divider().padding(.leading, Spacing.xxxl)
                    SettingsRow(systemImage: "heart.text.square", title: "Health & location access", detail: "Not connected")
                }
            }
            if viewModel.buildInfo.isDevelopment {
                developerSection
            }
        }
        .task { await viewModel.load() }
    }

    private func header(_ content: ProfileViewModel.Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Banner(seed: content.profile.handle.hashValue)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            HStack(alignment: .bottom) {
                Avatar(initials: content.profile.initials, size: 72)
                    .offset(y: -Spacing.xl)
                Spacer()
                Button("Edit profile") {} // Phase 03.
                    .buttonStyle(.inItSecondary)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(content.profile.displayName).font(Typography.title2).foregroundStyle(colors.textPrimary)
                Text("@\(content.profile.handle)").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                if let bio = content.profile.bio {
                    Text(bio).font(Typography.body).foregroundStyle(colors.textPrimary).padding(.top, Spacing.xs)
                }
            }
            .padding(.horizontal, Spacing.xs)
        }
    }

    private func stats(_ content: ProfileViewModel.Content) -> some View {
        HStack(spacing: Spacing.md) {
            StatTile(value: "\(content.goalCount)", label: "Goals")
            StatTile(value: "\(content.circleCount)", label: "Circles")
            StatTile(value: "0", label: "Unlocks")
        }
    }

    private var developerSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Development", subtitle: "Only visible in development builds")
            Card(tinted: true) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    LabeledContent("Environment", value: viewModel.buildInfo.environmentName)
                    LabeledContent("Backend", value: viewModel.buildInfo.backendDescription)
                    LabeledContent("Version", value: "\(viewModel.buildInfo.version) (\(viewModel.buildInfo.build))")
                    if let auth = viewModel.state.value?.authState {
                        LabeledContent("Auth", value: ProfileViewModel.authDescription(auth))
                    }
                }
                .font(Typography.footnote)
                .foregroundStyle(colors.textSecondary)
            }
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    @Environment(\.colors) private var colors

    var body: some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(value).font(Typography.numeral).foregroundStyle(colors.textPrimary)
                Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsRow: View {
    let systemImage: String
    let title: String
    let detail: String
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: systemImage).foregroundStyle(colors.accentStrong).frame(width: 24)
            Text(title).font(Typography.body).foregroundStyle(colors.textPrimary)
            Spacer()
            Text(detail).font(Typography.footnote).foregroundStyle(colors.textTertiary)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(colors.textTertiary)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

#if os(iOS)
    #Preview("Profile") {
        ProfileView(viewModel: ProfileViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
