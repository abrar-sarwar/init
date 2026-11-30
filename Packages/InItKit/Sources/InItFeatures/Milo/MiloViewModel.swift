import Foundation
import InItCore
import InItDesignSystem
import Observation

@MainActor
@Observable
public final class MiloViewModel {
    public private(set) var messages: [MiloChatMessage] = []
    public private(set) var expression: MiloExpression = .happy
    public private(set) var isThinking = false
    public private(set) var appearance: MiloAppearance = .default
    public var draft = ""
    private var profile: UserProfile?
    private let dependencies: AppDependencies
    private var started = false

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var style: MiloStyle {
        MiloStyle(colorID: appearance.colorID, outfitID: appearance.outfitID, accessoryID: appearance.accessoryID)
    }

    public var suggestions: [String] {
        MiloPersonality.starterPrompts
    }

    public func load() async {
        profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID)
        appearance = profile?.miloAppearance ?? .default
        guard !started else { return }
        started = true
        let context = await makeContext()
        let name = context.displayName.split(separator: " ").first.map(String.init) ?? "there"
        let open = context.goals.filter { !$0.snapshot.isComplete }.count
        let opener = context.goals.isEmpty
            ? "Hi \(name), I'm Milo! Tell me something you want to get better at and I'll help you turn it into a goal."
            : "Hi \(name)! You've got \(open) \(open == 1 ? "thing" : "things") open right now. Want a plan for today?"
        messages = [MiloChatMessage(role: .milo, text: opener)]
        expression = MiloExpression(rawValue: dependencies.milo.mood(for: context.goals.map(\.snapshot)).rawValue) ?? .happy
    }

    private func makeContext() async -> MiloContext {
        let now = dependencies.dateProvider.now()
        let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        var states: [MiloContext.GoalState] = []
        for goal in goals {
            let entries = await (try? dependencies.goals.entries(for: goal.id)) ?? []
            states.append(.init(goal: goal, snapshot: dependencies.engine.snapshot(for: goal, entries: entries, asOf: now)))
        }
        return MiloContext(displayName: profile?.displayName ?? "friend", interests: profile?.interests ?? [], goals: states, now: now)
    }

    public func send(_ text: String? = nil) async {
        let content = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, !isThinking else { return }
        draft = ""
        messages.append(MiloChatMessage(role: .user, text: content))
        isThinking = true
        expression = .thinking
        let context = await makeContext()
        let reply: MiloReply
        do {
            reply = try await MiloPersonality.polish(dependencies.miloProvider.reply(to: content, history: messages, context: context))
        } catch {
            reply = MiloReply(text: "I lost my train of thought there. Mind asking again?", mood: .thinking)
        }
        try? await Task.sleep(for: .milliseconds(350)) // a beat, so replies don't feel instant and robotic
        messages.append(MiloChatMessage(role: .milo, text: reply.text, proposal: reply.proposal))
        expression = MiloExpression(rawValue: reply.mood.rawValue) ?? .happy
        isThinking = false
    }

    /// The only way a proposal becomes a goal: the user taps approve.
    public func approve(_ message: MiloChatMessage) async -> Goal? {
        guard let proposal = message.proposal, !message.proposalAccepted,
              let index = messages.firstIndex(where: { $0.id == message.id }) else { return nil }
        let goal = proposal.makeGoal(ownerID: dependencies.currentUserID, now: dependencies.dateProvider.now())
        do {
            try await dependencies.goals.save(goal)
            messages[index].proposalAccepted = true
            messages.append(MiloChatMessage(
                role: .milo,
                text: "Done! \"\(goal.title)\" is on your Today. It's private until you decide to share it."
            ))
            expression = .cheering
            return goal
        } catch {
            messages.append(MiloChatMessage(role: .milo, text: "I couldn't save that goal. Want to try again?"))
            return nil
        }
    }

    public func dismissProposal(_ message: MiloChatMessage) {
        guard let index = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[index].proposal = nil
        messages.append(MiloChatMessage(role: .milo, text: "No problem. Tell me what you'd change and I'll take another pass."))
    }

    public func setAppearance(_ new: MiloAppearance) async {
        appearance = new
        guard var profile else { return }
        profile.miloAppearance = new
        try? await dependencies.profiles.update(profile)
        self.profile = profile
    }
}
