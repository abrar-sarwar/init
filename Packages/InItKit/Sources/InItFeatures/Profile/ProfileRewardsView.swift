import InItCore
import InItDesignSystem
import SwiftUI

/// The sheet behind the profile screen's "Frames & banners" row: the same content the wardrobe's Profile section shows.
@MainActor
public struct ProfileRewardsView: View {
    @State private var viewModel: ProfileRewardsViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let topID = "profile.rewards.top"

    public init(viewModel: ProfileRewardsViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    ProfileRewardsContent(viewModel: viewModel, identifierPrefix: "profile.rewards")
                        .padding(.horizontal, Spacing.screenMargin)
                        .padding(.vertical, Spacing.md)
                        .id(Self.topID)
                }
                // The preview and "Wear it" sit above the list: choosing a row far down brings them back into view.
                .onChange(of: viewModel.previewed?.id) { _, id in
                    guard id != nil else { return }
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { proxy.scrollTo(Self.topID, anchor: .top) }
                }
            }
            .background(colors.background)
            .navigationTitle("Frames & banners")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("profile.rewards.close")
                }
            }
        }
        .task { await viewModel.load() }
        .onDisappear { Task { await viewModel.markViewed() } }
        .accessibilityIdentifier("screen.profileRewards")
    }
}

/// A preview on the person's own picture and banner, then every frame and banner. Tap one to try it on; owned
/// items can be worn or taken off, locked ones show what they take and can only be looked at.
@MainActor
public struct ProfileRewardsContent: View {
    let viewModel: ProfileRewardsViewModel
    let identifierPrefix: String
    @Environment(\.colors) private var colors

    public init(viewModel: ProfileRewardsViewModel, identifierPrefix: String) {
        self.viewModel = viewModel
        self.identifierPrefix = identifierPrefix
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ProfilePreviewHeader(
                profile: viewModel.profile, cosmetics: viewModel.shown
            )
            if let notice = viewModel.notice {
                Text(notice).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .accessibilityIdentifier("\(identifierPrefix).notice")
            }
            actions
            group("Frames", kind: .profileFrame)
            group("Banners", kind: .profileBanner)
            Text(
                "Earned, never bought. Friends and circle members only see the ones marked \"Others can see this one\", which our server can confirm. The rest are just for you."
            )
            .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    @ViewBuilder private var actions: some View {
        if viewModel.previewed != nil {
            HStack(spacing: Spacing.sm) {
                if viewModel.canTakeOff {
                    Button("Take it off") { Task { await viewModel.takeOff() } }
                        .buttonStyle(.inItSecondary)
                        .accessibilityIdentifier("\(identifierPrefix).takeOff")
                } else {
                    Button("Wear it") { Task { await viewModel.wear() } }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(!viewModel.canWear)
                        .accessibilityIdentifier("\(identifierPrefix).wear")
                }
            }
        }
    }

    private func group(_ title: String, kind: RewardKind) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(viewModel.entries(of: kind)) { entry in
                Button { viewModel.preview(entry) } label: {
                    row(entry)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wardrobe.profile.\(entry.reward.id)")
            }
        }
    }

    private func row(_ entry: ProfileRewardsViewModel.Entry) -> some View {
        let isPreviewed = viewModel.previewed?.id == entry.id
        return HStack(spacing: Spacing.md) {
            ProfileRewardSwatch(reward: entry.reward, profile: viewModel.profile)
                .opacity(entry.isOwned ? 1 : 0.45)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text(entry.reward.name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    if entry.isNew {
                        Text("New").font(Typography.label).foregroundStyle(colors.textOnAccent)
                            .padding(.horizontal, Spacing.xs).padding(.vertical, Size.hairline)
                            .background(colors.accent, in: Capsule())
                            .accessibilityHidden(true)
                    }
                    if entry.isWorn {
                        Chip("Wearing", systemImage: "checkmark")
                    }
                }
                // The preview line is Milo's, so it is in his voice; what it takes to earn it is plain text.
                Text(entry.isOwned ? entry.reward.previewCopy : entry.reward.requirement)
                    .font(entry.isOwned ? Typography.scriptSmall : Typography.caption)
                    .foregroundStyle(colors.textSecondary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Label(entry.audienceLabel, systemImage: entry.reward.isShownToOthers ? "person.2.fill" : "eye.slash")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
                    .accessibilityIdentifier("\(identifierPrefix).audience.\(entry.reward.id)")
            }
            Spacer(minLength: 0)
            if !entry.isOwned {
                Image(systemName: "lock.fill").foregroundStyle(colors.textTertiary)
            }
        }
        .padding(Spacing.sm)
        .background(isPreviewed ? colors.selected : colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
            isPreviewed ? colors.accentStrong : colors.border,
            lineWidth: isPreviewed ? Size.selectionStroke : Size.hairline
        ))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label(entry))
        .accessibilityAddTraits(isPreviewed ? .isSelected : [])
    }

    private func label(_ entry: ProfileRewardsViewModel.Entry) -> String {
        var parts = [entry.reward.name]
        if entry.isNew {
            parts.append("new")
        }
        if entry.isWorn {
            parts.append("wearing")
        }
        if !entry.isOwned {
            parts.append("locked. \(entry.reward.requirement)")
        }
        parts.append(entry.audienceLabel)
        return parts.joined(separator: ", ")
    }
}

/// The person's banner with their framed picture on it, as it would look on their profile.
struct ProfilePreviewHeader: View {
    let profile: UserProfile?
    let cosmetics: ProfileCosmetics
    @Environment(\.colors) private var colors

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if ProfileBannerStyle(rewardID: cosmetics.bannerID) != nil {
                    ProfileBannerView(rewardID: cosmetics.bannerID, aspectRatio: 2.8)
                } else {
                    Banner(seed: Banner.seed(for: profile?.handle ?? "you"), height: 110)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            FramedAvatar(initials: profile?.initials ?? "?", url: profile?.avatarURL, size: 72, frameID: cosmetics.frameID)
                .padding(.leading, Spacing.md)
                .offset(y: Spacing.lg)
        }
        .padding(.bottom, Spacing.lg)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of your profile")
        .accessibilityIdentifier("profile.rewards.preview")
    }
}

/// A small picture of one frame or banner, drawn by the design system.
private struct ProfileRewardSwatch: View {
    let reward: RewardDefinition
    let profile: UserProfile?

    var body: some View {
        ZStack {
            if reward.kind == .profileBanner {
                ProfileBannerView(rewardID: reward.id, aspectRatio: Size.swatchWidth / Size.bannerSwatchHeight)
                    .frame(width: Size.swatchWidth)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            } else {
                FramedAvatar(initials: profile?.initials ?? "?", url: profile?.avatarURL, size: Size.iconBadge, frameID: reward.id)
            }
        }
        .frame(width: Size.swatchWidth, height: Size.swatchHeight)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
    #Preview("Frames and banners") {
        ProfileRewardsView(viewModel: ProfileRewardsViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
