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
    public enum Collection: String, Identifiable {
        case published = "Your clips"
        case saved = "Saved clips"
        public var id: String {
            rawValue
        }
    }

    public private(set) var posts: [VideoPost] = []
    public private(set) var savedIDs: Set<VideoPostID> = []
    public private(set) var authors: [UserID: UserProfile] = [:]
    public private(set) var myGoals: [Goal] = []
    public private(set) var shareableCircles: [InItCore.Circle] = []
    public private(set) var shareableChallenges: [Challenge] = []
    public let collection: Collection?
    public private(set) var errorMessage: String?
    public private(set) var adoptedTitle: String?
    public private(set) var isPublishing = false
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies, collection: Collection? = nil) {
        self.dependencies = dependencies
        self.collection = collection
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
        let viewer = me
        async let feed = try? repo.feed(for: viewer)
        async let bookmarks = try? repo.savedPosts(for: viewer)
        async let discoverable = try? dependencies.circles.discoverableCircles()
        async let joined = try? dependencies.circles.circles(containing: viewer)
        async let publicChallenges = dependencies.challenges.discoverableChallenges()
        let loaded = await (feed ?? []).filter { !hidden.contains($0.authorID) }
        let saved = await bookmarks ?? []
        let eligible = loaded.filter { post in
            switch collection {
            case .published: post.authorID == me
            case .saved: saved.contains(post.id)
            case nil: true
            }
        }
        let knownCircles = await discoverable ?? []
        let memberships = await joined ?? []
        let circles = (knownCircles.filter(\.visibility.isDiscoverable) + memberships).filter { !hidden.contains($0.ownerID) }
        let circleIDs = Set(circles.map(\.id))
        let challenges = await publicChallenges.filter { challenge in
            challenge.visibility == .public && (challenge.circleID.map(circleIDs.contains) ?? true) &&
                !hidden.contains(challenge.creatorID)
        }
        let challengeIDs = Set(challenges.map(\.id))
        posts = eligible.map { post in
            var visible = post
            visible.likedBy = post.likedBy.filter { !hidden.contains($0) }
            if let circleID = post.circleID, !circleIDs.contains(circleID) {
                visible.circleID = nil
            }
            if let challengeID = post.challengeID, !challengeIDs.contains(challengeID) {
                visible.challengeID = nil
            }
            return visible
        }
        shareableCircles = memberships.filter { $0.visibility.isDiscoverable && !hidden.contains($0.ownerID) }
        shareableChallenges = challenges
        savedIDs = saved
        authors = authors.filter { !hidden.contains($0.key) }
        let ids = Array(Set(posts.map(\.authorID)))
        for profile in await (try? dependencies.profiles.profiles(for: ids)) ?? [] {
            authors[profile.id] = profile
        }
        myGoals = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
    }

    public func authorName(_ post: VideoPost) -> String {
        authors[post.authorID]?.displayName ?? "Member"
    }

    public func toggleSave(_ post: VideoPost) async {
        let shouldSave = !savedIDs.contains(post.id)
        do {
            try await dependencies.videos?.setSaved(shouldSave, postID: post.id, by: me)
            savedIDs = try await (dependencies.videos?.savedPosts(for: me)) ?? []
        } catch {
            errorMessage = "Couldn't update your saved clips."
        }
    }

    public func comments(on post: VideoPost) async throws -> [VideoComment] {
        let hidden = await dependencies.blocks.hidden(from: me)
        guard !hidden.contains(post.authorID), let repo = dependencies.videos else { return [] }
        let comments = try await repo.comments(on: post.id, viewer: me).filter { !hidden.contains($0.authorID) }
        let missing = Set(comments.map(\.authorID)).subtracting(authors.keys)
        for profile in await (try? dependencies.profiles.profiles(for: Array(missing))) ?? [] {
            authors[profile.id] = profile
        }
        return comments
    }

    public func addComment(_ text: String, to post: VideoPost) async throws {
        guard let repo = dependencies.videos, await !dependencies.blocks.hidden(from: me).contains(post.authorID) else {
            throw RepositoryError.unauthorized
        }
        try await repo.addComment(VideoComment(
            postID: post.id,
            authorID: me,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: dependencies.dateProvider.now()
        ))
    }

    public func reportComment(_ comment: VideoComment) async throws {
        try await dependencies.videos?.reportComment(comment.id, by: me)
    }

    public func attachedCircle(for post: VideoPost) async -> InItCore.Circle? {
        guard let id = post.circleID, let manager = dependencies.circleManager,
              let circle = try? await manager.circle(id: id),
              await !dependencies.blocks.hidden(from: me).contains(circle.ownerID) else { return nil }
        if circle.visibility.isDiscoverable {
            return circle
        }
        return await manager.membership(of: me, in: id).isMember ? circle : nil
    }

    public func toggleLike(_ post: VideoPost) async {
        try? await dependencies.videos?.toggleLike(postID: post.id, by: me)
        await load()
    }

    public func block(_ post: VideoPost) async {
        await dependencies.blocks.setBlocked(true, user: post.authorID, by: me)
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

    /// The last proposal looked like a goal the viewer already has; it goes to the editor, which asks first.
    public private(set) var adoptionNeedsReview = false

    /// "Start this journey": the viewer approved the proposal, so the goal is created (private by default). A proposal
    /// like a goal they already have is not saved here (`adoptionNeedsReview`).
    public func adopt(_ proposal: GoalProposal) async -> Goal? {
        let goal = proposal.makeGoal(ownerID: me, now: dependencies.dateProvider.now())
        let existing = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
        adoptionNeedsReview = !GoalSimilarity.similar(to: goal, among: existing).isEmpty
        if adoptionNeedsReview {
            return nil
        }
        do {
            try await dependencies.goals.save(goal)
            adoptedTitle = goal.title
            return goal
        } catch {
            errorMessage = "Couldn't start that journey."
            return nil
        }
    }

    public func publish(
        videoData: Data?,
        fileExtension: String,
        caption: String,
        journeyGoal: Goal?,
        circleID: CircleID? = nil,
        challengeID: ChallengeID? = nil
    ) async -> Bool {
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
                journey: journeyGoal.flatMap { $0.category.isSensitiveByDefault ? nil : JourneyTemplate(goal: $0) },
                circleID: circleID.flatMap { id in shareableCircles.contains { $0.id == id } ? id : nil },
                challengeID: challengeID.flatMap { id in shareableChallenges.contains { $0.id == id } ? id : nil }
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
    private let embedded: Bool
    private let isVisible: Bool
    private let dependencies: AppDependencies?
    @State private var paused = false
    @State private var muted = true
    @Environment(\.scenePhase) private var scenePhase
    private let onGoalCreated: () -> Void
    private let onAskMilo: ((GoalProposal) -> Void)?
    @State private var current: VideoPostID?
    @State private var proposal: GoalProposal?
    @State private var showComposer = false
    @State private var showMessages = false
    @State private var commentingOn: VideoPost?
    @State private var creator: UserProfile?
    @State private var attachedCircle: InItCore.Circle?
    @State private var attachedChallenge: Challenge?
    @State private var editingJourney: GoalProposal?
    @State private var pendingJourneyEdit: GoalProposal?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(
        viewModel: ClipsFeedViewModel,
        embedded: Bool = false,
        isVisible: Bool = true,
        dependencies: AppDependencies? = nil,
        onAskMilo: ((GoalProposal) -> Void)? = nil,
        onGoalCreated: @escaping () -> Void = {}
    ) {
        _viewModel = State(initialValue: viewModel)
        self.onGoalCreated = onGoalCreated
        self.embedded = embedded
        self.isVisible = isVisible
        self.dependencies = dependencies
        self.onAskMilo = onAskMilo
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if viewModel.posts.isEmpty {
                EmptyState(
                    systemImage: "play.rectangle",
                    title: "No clips yet",
                    message: "Be the first to share a moment from your journey.",
                    actionTitle: viewModel.isAvailable ? "Post a clip" : nil
                ) { showComposer = true }
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(viewModel.posts) { post in
                            ClipPage(
                                post: post,
                                author: viewModel.authors[post.authorID],
                                isActive: current == post.id && isVisible && scenePhase == .active &&
                                    commentingOn == nil && creator == nil && proposal == nil && editingJourney == nil &&
                                    attachedCircle == nil && attachedChallenge == nil && !showComposer && !showMessages,
                                paused: paused,
                                muted: muted,
                                embedded: embedded,
                                isLiked: post.likedBy.contains(viewModel.me),
                                isSaved: viewModel.savedIDs.contains(post.id),
                                isMine: post.authorID == viewModel.me
                            ) {
                                Task { await viewModel.toggleLike(post) }
                            } onStartJourney: {
                                proposal = post.journey?.proposal(crediting: viewModel.authorName(post))
                            } onReport: {
                                Task { await viewModel.report(post) }
                            } onBlock: {
                                Task { await viewModel.block(post) }
                            } onComment: {
                                commentingOn = post
                            } onSave: {
                                Task { await viewModel.toggleSave(post) }
                            } onCreator: {
                                creator = viewModel.authors[post.authorID]
                            } onCircle: {
                                Task { attachedCircle = await viewModel.attachedCircle(for: post) }
                            } onChallenge: {
                                attachedChallenge = viewModel.shareableChallenges.first { $0.id == post.challengeID }
                            } onPause: {
                                paused.toggle()
                            } onMute: {
                                muted.toggle()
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
                if !embedded {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.bold)).padding(Spacing.md).background(
                        .ultraThinMaterial,
                        in: Circle()
                    ) }
                    .accessibilityLabel("Close clips")
                    .accessibilityIdentifier("clips.close")
                }
                if !embedded {
                    Spacer()
                }
                Text(embedded ? "Explore" : (viewModel.collection?.rawValue ?? "Clips")).font(Typography.headline).foregroundStyle(.white)
                Spacer()
                Button { showComposer = true } label: { Image(systemName: "plus").font(.body.weight(.bold)).padding(Spacing.md).background(
                    .ultraThinMaterial,
                    in: Circle()
                ) }
                .accessibilityLabel("Post a clip")
                .accessibilityIdentifier("clips.post")
                .disabled(!viewModel.isAvailable)
                if embedded, let dependencies {
                    MessagesShortcut(dependencies: dependencies, overlayStyle: true, isActive: isVisible) {
                        showMessages = $0
                    }
                }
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
        .sheet(item: $proposal, onDismiss: {
            editingJourney = pendingJourneyEdit
            pendingJourneyEdit = nil
        }) { proposal in
            JourneySheet(
                proposal: proposal,
                onCustomize: dependencies == nil ? nil : { pendingJourneyEdit = proposal },
                onAskMilo: onAskMilo.map { ask in { ask(proposal) } }
            ) {
                Task {
                    if await viewModel.adopt(proposal) != nil {
                        onGoalCreated()
                    } else if viewModel.adoptionNeedsReview, dependencies != nil {
                        // The editor raises the similar goal before anything is created. The sheet may already have
                        // closed while the goals were read: then open the editor now instead of on its dismissal.
                        if self.proposal == nil {
                            editingJourney = proposal
                        } else {
                            pendingJourneyEdit = proposal
                            self.proposal = nil
                        }
                    }
                }
            }
        }
        .sheet(item: $commentingOn) { post in
            ClipCommentsView(post: post, viewModel: viewModel)
        }
        .sheet(item: $creator) { profile in
            NavigationStack {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Avatar(initials: profile.initials, url: profile.avatarURL, size: Size.miloCompanion)
                    Text(profile.displayName).font(Typography.display)
                    Text("@\(profile.handle)").font(Typography.body).foregroundStyle(colors.textSecondary)
                    if let bio = profile.bio {
                        Text(bio).font(Typography.body)
                    }
                }
                .padding(Spacing.screenMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .navigationTitle("Creator")
                .toolbar { Button("Done") { creator = nil } }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $attachedCircle) { circle in
            if let dependencies {
                NavigationStack {
                    CircleDetailView(circle: circle, dependencies: dependencies)
                        .toolbar { Button("Done") { attachedCircle = nil } }
                }
            }
        }
        .sheet(item: $attachedChallenge) { challenge in
            if let dependencies {
                NavigationStack {
                    ChallengeDetailView(challengeID: challenge.id, dependencies: dependencies)
                        .toolbar { Button("Done") { attachedChallenge = nil } }
                }
            }
        }
        .sheet(item: $editingJourney) { draft in
            if let dependencies {
                GoalEditorView(viewModel: GoalEditorViewModel(dependencies: dependencies, proposal: draft)) { _ in
                    onGoalCreated()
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
        .onChange(of: current) { paused = false }
        .onChange(of: viewModel.posts.map(\.id)) { _, ids in
            if current.map(ids.contains) != true {
                current = ids.first
            }
        }
        .accessibilityIdentifier(embedded ? "screen.explore" : "screen.clips")
    }
}

/// One clip. Text sits on footage over a scrim, so it is intentionally white rather than themed.
private struct ClipPage: View {
    let post: VideoPost
    let author: UserProfile?
    let isActive: Bool
    let paused: Bool
    let muted: Bool
    let embedded: Bool
    let isLiked: Bool
    let isSaved: Bool
    let isMine: Bool
    let onLike: () -> Void
    let onStartJourney: () -> Void
    let onReport: () -> Void
    let onBlock: () -> Void
    let onComment: () -> Void
    let onSave: () -> Void
    let onCreator: () -> Void
    let onCircle: () -> Void
    let onChallenge: () -> Void
    let onPause: () -> Void
    let onMute: () -> Void
    let onDelete: () -> Void
    @Environment(\.colors) private var colors
    @Environment(\.floatingBarClearance) private var barClearance

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let url = post.videoURL {
                if isActive {
                    LoopingVideo(url: url, isActive: !paused, isMuted: muted)
                } else {
                    Color.black
                }
            } else {
                SampleBackdrop(seed: Int(post.id.rawValue.uuid.0))
            }
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
            HStack(alignment: .bottom, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Button(action: onCreator) {
                        HStack(spacing: Spacing.sm) {
                            FramedAvatar(
                                initials: author?.initials ?? "?",
                                url: author?.avatarURL,
                                size: Size.miloRow,
                                frameID: author?.equippedFrameID
                            )
                            Text(author?.displayName ?? "Member").font(Typography.bodyEmphasis)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(author == nil)
                    .accessibilityLabel("View \(author?.displayName ?? "creator")'s profile")
                    if post.isSample {
                        Chip("Sample post · no footage", systemImage: "theatermasks", tone: .warning)
                    }
                    Text(post.caption).font(Typography.body).foregroundStyle(.white).lineLimit(4)
                    if post.circleID != nil {
                        Button(action: onCircle) { Label("View Circle", systemImage: "person.2") }
                            .buttonStyle(.plain)
                    }
                    if post.challengeID != nil {
                        Button(action: onChallenge) { Label("View Challenge", systemImage: "flag") }
                            .buttonStyle(.plain)
                    }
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
                    if post.videoURL != nil {
                        Button(action: onPause) { Image(systemName: paused ? "play.fill" : "pause.fill") }
                            .accessibilityLabel(paused ? "Play" : "Pause")
                        Button(action: onMute) { Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                            .accessibilityLabel(muted ? "Unmute" : "Mute")
                    }
                    if let url = post.videoURL {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share clip")
                    }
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
                    Button(action: onComment) { Image(systemName: "bubble") }
                        .accessibilityLabel("Comments")
                    Button(action: onSave) { Image(systemName: isSaved ? "bookmark.fill" : "bookmark") }
                        .accessibilityLabel(isSaved ? "Remove from saved clips" : "Save clip")
                    Menu {
                        if isMine {
                            Button(role: .destructive, action: onDelete) { Label("Remove my clip", systemImage: "trash") }
                        } else {
                            Button(role: .destructive, action: onBlock) { Label("Block creator", systemImage: "hand.raised") }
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
            .foregroundStyle(.white)
            // The page runs under the safe area, so the tab bar and the home indicator are both cleared here.
            .padding(.bottom, embedded ? barClearance + Spacing.xxxl : Spacing.xxxl)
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
    let isMuted: Bool
    @State private var player = AVQueuePlayer()
    @State private var looper: AVPlayerLooper?

    var body: some View {
        VideoPlayer(player: player)
            .disabled(true)
            .onAppear {
                if looper == nil {
                    looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
                }
                player.isMuted = isMuted
                isActive ? player.play() : player.pause()
            }
            .onChange(of: isActive) { _, active in active ? player.play() : player.pause() }
            .onChange(of: isMuted) { _, muted in player.isMuted = muted }
            .onDisappear { player.pause() }
    }
}

private struct JourneySheet: View {
    let proposal: GoalProposal
    let onCustomize: (() -> Void)?
    let onAskMilo: (() -> Void)?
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
            if let onCustomize {
                Button("Customize the commitment") { dismiss()
                    onCustomize()
                }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
            }
            if let onAskMilo {
                Button("Ask Milo to personalize it") { dismiss()
                    onAskMilo()
                }
                .buttonStyle(.inIt(.tertiary, fullWidth: true))
            }
            Button("Not now") { dismiss() }.buttonStyle(.inIt(.tertiary, fullWidth: true))
        }
        .padding(Spacing.screenMargin)
        .presentationDetents([.large])
        .background(colors.background)
    }
}

@MainActor
private struct ClipComposerView: View {
    @Bindable var viewModel: ClipsFeedViewModel
    @State private var caption = ""
    @State private var videoData: Data?
    @State private var attachGoal: Goal?
    @State private var attachCircle: CircleID?
    @State private var attachChallenge: ChallengeID?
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
                    if !viewModel.shareableCircles.isEmpty {
                        Picker("Attach a Circle", selection: $attachCircle) {
                            Text("None").tag(CircleID?.none)
                            ForEach(viewModel.shareableCircles) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    if !viewModel.shareableChallenges.isEmpty {
                        Picker("Attach a challenge", selection: $attachChallenge) {
                            Text("None").tag(ChallengeID?.none)
                            ForEach(viewModel.shareableChallenges) { Text($0.title).tag(Optional($0.id)) }
                        }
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
                                journeyGoal: attachGoal,
                                circleID: attachCircle,
                                challengeID: attachChallenge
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
