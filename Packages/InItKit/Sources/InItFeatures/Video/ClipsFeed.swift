import AVKit
import InItCore
import InItDesignSystem
import Observation
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

@MainActor
@Observable
public final class ClipsFeedViewModel {
    public private(set) var posts: [VideoPost] = []
    public private(set) var authors: [UserID: UserProfile] = [:]
    public private(set) var myGoals: [Goal] = []
    public private(set) var errorMessage: String?
    public private(set) var adoptedTitle: String?
    public private(set) var isPublishing = false
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var me: UserID {
        dependencies.currentUserID
    }

    public var isAvailable: Bool {
        dependencies.videos != nil
    }

    public func load() async {
        guard let repo = dependencies.videos else { return }
        // A block in either direction takes that person's clips out of the feed.
        let hidden = await dependencies.blocks.hidden(from: me)
        posts = await ((try? repo.feed(for: me)) ?? []).filter { $0.authorID == me || !hidden.contains($0.authorID) }
        let ids = Array(Set(posts.map(\.authorID)))
        for profile in await (try? dependencies.profiles.profiles(for: ids)) ?? [] {
            authors[profile.id] = profile
        }
        myGoals = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
    }

    public func authorName(_ post: VideoPost) -> String {
        authors[post.authorID]?.displayName ?? "Member"
    }

    public func toggleLike(_ post: VideoPost) async {
        try? await dependencies.videos?.toggleLike(postID: post.id, by: me)
        await load()
    }

    public func report(_ post: VideoPost) async {
        try? await dependencies.videos?.report(postID: post.id, by: me, reason: "Reported from feed")
        await load()
    }

    public func delete(_ post: VideoPost) async {
        do {
            try await dependencies.videos?.delete(postID: post.id, by: me)
            if let url = post.videoURL {
                await dependencies.media.delete(url)
            }
        } catch {
            errorMessage = (error as? VideoError)?.errorDescription ?? "Couldn't remove the clip."
        }
        await load()
    }

    /// "Start this journey": the viewer approved the proposal, so the goal is created (private by default).
    public func adopt(_ proposal: GoalProposal) async -> Goal? {
        let goal = proposal.makeGoal(ownerID: me, now: dependencies.dateProvider.now())
        do {
            try await dependencies.goals.save(goal)
            adoptedTitle = goal.title
            return goal
        } catch {
            errorMessage = "Couldn't start that journey."
            return nil
        }
    }

    public func publish(videoData: Data?, fileExtension: String, caption: String, journeyGoal: Goal?) async -> Bool {
        guard let repo = dependencies.videos else { return false }
        isPublishing = true
        defer { isPublishing = false }
        do {
            guard caption.count <= VideoLimits.maxCaptionLength else { throw VideoError.captionTooLong }
            var url: URL?
            if let videoData {
                url = try await dependencies.media.store(videoData, kind: .video, fileExtension: fileExtension, ownerID: me)
            }
            let post = VideoPost(
                authorID: me,
                caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                videoURL: url,
                journey: journeyGoal.map(JourneyTemplate.init(goal:))
            )
            try await repo.publish(post, now: dependencies.dateProvider.now())
            errorMessage = nil
            await load()
            return true
        } catch let error as VideoError {
            errorMessage = error.errorDescription
        } catch let error as MediaError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Couldn't post the clip."
        }
        return false
    }

    public func clearNotice() {
        adoptedTitle = nil
        errorMessage = nil
    }
}

/// Full-screen vertical clips. One page per clip, one player alive at a time.
@MainActor
public struct ClipsFeedView: View {
    @State private var viewModel: ClipsFeedViewModel
    private let onGoalCreated: () -> Void
    @State private var current: VideoPostID?
    @State private var proposal: GoalProposal?
    @State private var showComposer = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: ClipsFeedViewModel, onGoalCreated: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: viewModel)
        self.onGoalCreated = onGoalCreated
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if viewModel.posts.isEmpty {
                EmptyState(
                    systemImage: "play.rectangle",
                    title: "No clips yet",
                    message: "Be the first to share a moment from your journey.",
                    actionTitle: "Post a clip"
                ) { showComposer = true }
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(viewModel.posts) { post in
                            ClipPage(
                                post: post,
                                author: viewModel.authors[post.authorID],
                                isActive: current == post.id,
                                isLiked: post.likedBy.contains(viewModel.me),
                                isMine: post.authorID == viewModel.me
                            ) {
                                Task { await viewModel.toggleLike(post) }
                            } onStartJourney: {
                                proposal = post.journey?.proposal(crediting: viewModel.authorName(post))
                            } onReport: {
                                Task { await viewModel.report(post) }
                            } onDelete: {
                                Task { await viewModel.delete(post) }
                            }
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(post.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $current)
                .scrollIndicators(.hidden)
                .ignoresSafeArea()
            }
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.bold)).padding(Spacing.md).background(
                    .ultraThinMaterial,
                    in: Circle()
                ) }
                .accessibilityLabel("Close clips")
                .accessibilityIdentifier("clips.close")
                Spacer()
                Text("Clips").font(Typography.headline).foregroundStyle(.white)
                Spacer()
                Button { showComposer = true } label: { Image(systemName: "plus").font(.body.weight(.bold)).padding(Spacing.md).background(
                    .ultraThinMaterial,
                    in: Circle()
                ) }
                .accessibilityLabel("Post a clip")
                .accessibilityIdentifier("clips.post")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Spacing.lg)
            if let title = viewModel.adoptedTitle {
                NoticeBanner("\"\(title)\" is on your Today.", kind: .success)
                    .padding(.horizontal, Spacing.lg).padding(.top, 64)
                    .task { try? await Task.sleep(for: .seconds(3))
                        viewModel.clearNotice()
                    }
            }
        }
        .sheet(item: $proposal) { proposal in
            JourneySheet(proposal: proposal) {
                Task {
                    if await viewModel.adopt(proposal) != nil {
                        onGoalCreated()
                    }
                }
            }
        }
        .sheet(isPresented: $showComposer) { ClipComposerView(viewModel: viewModel) }
        .task {
            await viewModel.load()
            if current == nil {
                current = viewModel.posts.first?.id
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.clips")
    }
}

/// One clip. Text sits on footage over a scrim, so it is intentionally white rather than themed.
private struct ClipPage: View {
    let post: VideoPost
    let author: UserProfile?
    let isActive: Bool
    let isLiked: Bool
    let isMine: Bool
    let onLike: () -> Void
    let onStartJourney: () -> Void
    let onReport: () -> Void
    let onDelete: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let url = post.videoURL {
                LoopingVideo(url: url, isActive: isActive)
            } else {
                SampleBackdrop(seed: Int(post.id.rawValue.uuid.0))
            }
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
            HStack(alignment: .bottom, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack(spacing: Spacing.sm) {
                        MemberMilo(profile: author, size: Size.miloRow)
                        Text(author?.displayName ?? "Member").font(Typography.bodyEmphasis).foregroundStyle(.white)
                    }
                    if post.isSample {
                        Chip("Sample post · no footage", systemImage: "theatermasks", tone: .warning)
                    }
                    Text(post.caption).font(Typography.body).foregroundStyle(.white).lineLimit(4)
                    if let journey = post.journey {
                        Button(action: onStartJourney) {
                            HStack(spacing: Spacing.sm) {
                                Image(systemName: journey.category.symbolName)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text("Start this journey").font(Typography.label)
                                    Text(journey.title).font(Typography.bodyEmphasis).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.right.circle.fill").font(.title3)
                            }
                            .padding(Spacing.md)
                            .foregroundStyle(colors.textOnAccent)
                            .background(colors.accent, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("clips.startJourney")
                    }
                }
                VStack(spacing: Spacing.lg) {
                    Button(action: onLike) {
                        VStack(spacing: 2) {
                            Image(systemName: isLiked ? "heart.fill" : "heart").font(.title)
                                .foregroundStyle(isLiked ? colors.danger : .white)
                            Text("\(post.likedBy.count)").font(Typography.caption).foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLiked ? "Unlike" : "Like")
                    .accessibilityIdentifier("clips.like")
                    Menu {
                        if isMine {
                            Button(role: .destructive, action: onDelete) { Label("Remove my clip", systemImage: "trash") }
                        } else {
                            Button(role: .destructive, action: onReport) { Label("Report and hide", systemImage: "flag") }
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.title2).foregroundStyle(.white).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("clips.more")
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.xxxl)
        }
        .clipped()
    }
}

private struct SampleBackdrop: View {
    let seed: Int
    @Environment(\.colors) private var colors

    var body: some View {
        // A brand tint per post, steady across launches, deepening so white captions stay legible.
        let tints = [colors.highlight, colors.sky, colors.butter, colors.lavender, colors.coral]
        ZStack {
            LinearGradient(
                colors: [tints[abs(seed) % tints.count], colors.accentStrong],
                startPoint: .top,
                endPoint: .bottom
            )
            MiloAvatarView(state: .relaxed, size: Size.miloStage, animated: false).accessibilityHidden(true)
        }
    }
}

/// AVKit player that loops and only plays while its page is on screen.
private struct LoopingVideo: View {
    let url: URL
    let isActive: Bool
    @State private var player = AVQueuePlayer()
    @State private var looper: AVPlayerLooper?

    var body: some View {
        VideoPlayer(player: player)
            .disabled(true)
            .onAppear {
                if looper == nil {
                    looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
                }
                player.isMuted = false
                isActive ? player.play() : player.pause()
            }
            .onChange(of: isActive) { _, active in active ? player.play() : player.pause() }
            .onDisappear { player.pause() }
    }
}

private struct JourneySheet: View {
    let proposal: GoalProposal
    let onStart: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            // Milo offers; nothing is added until the person says so.
            MiloSays("Want to make this journey your own?", state: .curious)
            Card(tinted: true) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text(proposal.title).font(Typography.headline)
                    Text(proposal.rationale).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    FlowLayout(spacing: Spacing.xs) {
                        Chip(proposal.category.displayName, systemImage: proposal.category.symbolName)
                        Chip(ProgressFormatter.rhythm(proposal.target.cadence))
                        Chip("Private", systemImage: "lock")
                    }
                }
            }
            Button("Add to my goals") { onStart()
                dismiss()
            }.buttonStyle(.inIt(.primary, fullWidth: true)).accessibilityIdentifier("clips.journey.confirm")
            Button("Not now") { dismiss() }.buttonStyle(.inIt(.tertiary, fullWidth: true))
        }
        .padding(Spacing.screenMargin)
        .presentationDetents([.medium])
        .background(colors.background)
    }
}

@MainActor
private struct ClipComposerView: View {
    @Bindable var viewModel: ClipsFeedViewModel
    @State private var caption = ""
    @State private var videoData: Data?
    @State private var attachGoal: Goal?
    @State private var isLoadingVideo = false
    #if canImport(PhotosUI)
        @State private var item: PhotosPickerItem?
    #endif
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    #if canImport(PhotosUI)
                        PhotosPicker(selection: $item, matching: .videos) {
                            Label(
                                videoData == nil ? "Choose a video (up to \(Int(VideoLimits.maxDurationSeconds)) seconds)" :
                                    "Video selected. Tap to change",
                                systemImage: videoData == nil ? "video.badge.plus" : "checkmark.circle.fill"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.inIt(.tertiary, fullWidth: true))
                        .onChange(of: item) { _, new in
                            guard let new else { return }
                            isLoadingVideo = true
                            Task {
                                videoData = try? await new.loadTransferable(type: Data.self)
                                isLoadingVideo = false
                            }
                        }
                    #endif
                    if isLoadingVideo {
                        ProgressView("Preparing video…")
                    }
                    InItTextField("Say something about it", text: $caption, systemImage: "text.bubble", identifier: "clips.caption")
                    Text("\(VideoLimits.maxCaptionLength - caption.count) characters left").font(Typography.caption)
                        .foregroundStyle(colors.textTertiary)
                    if !viewModel.myGoals.isEmpty {
                        Text("Attach a goal so viewers can start the same journey").font(Typography.headline)
                        FlowLayout(spacing: Spacing.sm) {
                            ForEach(viewModel.myGoals.filter { !$0.category.isSensitiveByDefault }) { goal in
                                SelectableChip(goal.title, systemImage: goal.category.symbolName, isSelected: attachGoal?.id == goal.id) {
                                    attachGoal = attachGoal?.id == goal.id ? nil : goal
                                }
                            }
                        }
                        Text("Only the goal's shape is shared (title and target), never your progress. Sensitive goals can't be attached.")
                            .font(Typography.caption).foregroundStyle(colors.textTertiary)
                    }
                    if let message = viewModel.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                    Button {
                        Task {
                            if await viewModel.publish(
                                videoData: videoData,
                                fileExtension: "mov",
                                caption: caption,
                                journeyGoal: attachGoal
                            ) {
                                dismiss()
                            }
                        }
                    } label: {
                        HStack {
                            if viewModel.isPublishing {
                                ProgressView().tint(colors.textOnAccent)
                            }
                            Text("Post clip")
                        }
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .disabled(viewModel
                        .isPublishing || isLoadingVideo || (videoData == nil && caption.trimmingCharacters(in: .whitespaces).isEmpty))
                    .accessibilityIdentifier("clips.publish")
                }
                .padding(Spacing.screenMargin)
            }
            .background(colors.background)
            .navigationTitle("New clip")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
