import Foundation
import InItCore
import Observation

/// Discovery: search, categories, deterministic recommendations with explanations.
@MainActor
@Observable
public final class ExploreViewModel {
    public struct Recommendation: Identifiable, Sendable, Hashable {
        public let circle: InItCore.Circle
        public let score: Double
        public let reasons: [String]
        public var id: CircleID {
            circle.id
        }
    }

    public var query = ""
    public var selectedCategory: GoalCategory?
    public private(set) var state: LoadState<[InItCore.Circle]> = .idle
    public private(set) var recommendations: [Recommendation] = []
    public private(set) var memberIDs: Set<CircleID> = []
    /// Pods for the recommended circles, as this viewer may see them.
    public private(set) var pods: [CircleID: PodAssembler.Pod] = [:]
    /// Opt-in challenges with a disclosed sponsor or reward. Circle and community challenges load in their own section.
    public private(set) var sponsoredChallenges: [SponsoredChallenge] = []
    private var interests: Set<GoalCategory> = []
    private var dismissedRecommendations: Set<CircleID> = []
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var all: [InItCore.Circle] {
        state.value ?? []
    }

    public var results: [InItCore.Circle] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { circle in
            (selectedCategory.map { circle.focusCategories.contains($0) } ?? true)
                &&
                (q.isEmpty || circle.name.lowercased().contains(q) || (circle.tagline ?? "").lowercased().contains(q) || circle
                    .focusCategories.contains { $0.displayName.lowercased().contains(q) })
        }
    }

    public var trending: [InItCore.Circle] {
        Array(all.sorted { $0.memberCount > $1.memberCount }.prefix(5))
    }

    public var isFiltering: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || selectedCategory != nil
    }

    public func load() async {
        if case .loading = state {
            return
        }
        if case .idle = state {
            state = .loading
        }
        do {
            let hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
            let circles = try await dependencies.circles.discoverableCircles().filter {
                ($0.visibility == .public || $0.visibility == .requestOnly) && !hidden.contains($0.ownerID)
            }
            let mine = try await dependencies.circles.circles(containing: dependencies.currentUserID)
            memberIDs = Set(mine.map(\.id))
            let profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID)
            let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
            interests = Set((profile?.interests ?? []) + goals.map(\.category))
            state = .loaded(circles)
            let now = dependencies.dateProvider.now()
            sponsoredChallenges = await ((try? dependencies.sponsoredChallenges?.challenges()) ?? [])
                .filter { $0.isValid && $0.isOpen(at: now) }
            recommendations = Self.rank(
                circles.filter { !memberIDs.contains($0.id) && !$0.isFull && !dismissedRecommendations.contains($0.id) },
                interests: interests,
                goalCategories: Set(goals.map(\.category))
            )
            // Pods for the circles shown as cards. Non-members get a closed pod and no member data.
            let assembler = PodAssembler(dependencies: dependencies)
            var loaded: [CircleID: PodAssembler.Pod] = [:]
            for recommendation in recommendations.prefix(3) {
                loaded[recommendation.circle.id] = await assembler.pod(for: recommendation.circle, limit: 5)
            }
            pods = loaded
        } catch {
            state = .failed(message: "Couldn't load communities. Check your connection and try again.")
        }
    }

    public func dismissRecommendation(_ id: CircleID) {
        dismissedRecommendations.insert(id)
        recommendations.removeAll { $0.id == id }
    }

    /// Deterministic v1 ranking. Weights are deliberately simple and explainable; see docs/MATCHMAKING_ENGINE.md (roadmap 04-10).
    public static func rank(
        _ circles: [InItCore.Circle],
        interests: Set<GoalCategory>,
        goalCategories: Set<GoalCategory>
    ) -> [Recommendation] {
        circles.compactMap { circle in
            var score = 0.0
            var reasons: [String] = []
            let overlap = Set(circle.focusCategories).intersection(interests)
            if !overlap.isEmpty {
                score += 3 * Double(overlap.count)
                reasons
                    .append("Because you're interested in \(overlap.map { $0.displayName.lowercased() }.sorted().joined(separator: ", "))")
            }
            let goalOverlap = Set(circle.focusCategories).intersection(goalCategories)
            if !goalOverlap.isEmpty {
                score += 2
                reasons.append("You have a \(goalOverlap.map(\.displayName).sorted()[0].lowercased()) goal")
            }
            score += min(2, log10(Double(max(circle.memberCount, 1))))
            if circle.memberCount >= 50 {
                // Size is a fact; "active" would be a claim we can't back up.
                reasons.append("A larger community")
            }
            if circle.visibility == .public {
                score += 0.5
                reasons.append("Open to join")
            }
            if circle.isOfficial {
                score += 0.25
            }
            guard score > 0.5 else { return nil }
            return Recommendation(circle: circle, score: score, reasons: Array(reasons.prefix(2)))
        }
        .sorted { ($0.score, $0.circle.name) > ($1.score, $1.circle.name) }
    }
}
