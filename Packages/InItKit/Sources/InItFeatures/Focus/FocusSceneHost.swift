import InItCore
import InItDesignSystem
import SwiftUI

extension FocusEnvironment {
    var look: FocusEnvironmentLook {
        switch self {
        case .cozyStudy: .cozy
        case .matchaCafe: .cafe
        case .rainyWindow: .rain
        case .quietGarden: .garden
        case .nightStudy: .night
        case .minimal: .minimal
        }
    }
}

/// A focus scene driven by the controller: the viewer's Milo alone, or everyone in the room, in the chosen environment.
/// The sky and plant follow the session, redrawn once a minute rather than every frame.
struct FocusSceneHost: View {
    let environment: FocusEnvironment
    let snapshot: FocusClockSnapshot?
    let roster: PodRoster?
    let peopleStates: [UserID: FocusParticipation.State]
    let myState: MiloAnimationState
    @Environment(\.miloStyle) private var miloStyle

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let progress = snapshot.map { $0.phase == .focus ? $0.phaseProgress : 1 } ?? 0
            let scene = FocusScene(environment: environment, progress: progress, isBreak: snapshot?.phase.isBreak ?? false)
            FocusSceneView(
                look: environment.look, dusk: scene.dusk, growth: scene.growth, isBreak: scene.isBreak,
                milos: milos, overflow: roster?.overflow ?? 0
            )
        }
    }

    private var milos: [FocusSceneMilo] {
        guard let roster, roster.seats.count > 1 else {
            return [FocusSceneMilo(id: "you", name: "You", style: miloStyle, state: myState, isViewer: true)]
        }
        return roster.seats.map { seat in
            FocusSceneMilo(
                id: seat.userID.description, name: seat.displayName, style: MiloStyle(seat.appearance),
                state: seat.isViewer ? myState : Self.state(for: peopleStates[seat.userID], onBreak: snapshot?.phase.isBreak == true),
                isViewer: seat.isViewer
            )
        }
    }

    static func state(for participation: FocusParticipation.State?, onBreak: Bool = false) -> MiloAnimationState {
        switch participation {
        case .focusing: onBreak ? .relaxed : .focused
        case .paused: .relaxed
        case .left: .proud
        case nil: .sleepy
        }
    }
}

extension FocusClockSnapshot {
    /// "24:59" or "1:05:09".
    var clockText: String {
        let total = Int((phaseRemaining ?? phaseElapsed).rounded(phaseRemaining == nil ? .down : .up))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            : String(format: "%02d:%02d", total / 60, total % 60)
    }

    var phaseCaption: String {
        switch phase {
        case .focus: phaseRemaining == nil ? "Focused" : "Focus"
        case .shortBreak: "Break"
        case .longBreak: "Long break"
        case .finished: "Done"
        }
    }
}
