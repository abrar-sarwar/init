import Foundation

/// Where Milo studies. Each environment is a look, drawn in code with the app's own palette: no photographs and no
/// borrowed art. The scene changes slowly as the session goes on (`FocusScene`).
public enum FocusEnvironment: String, Sendable, Codable, CaseIterable, Identifiable, Hashable {
    case cozyStudy
    case matchaCafe
    case rainyWindow
    case quietGarden
    case nightStudy
    case minimal

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .cozyStudy: "Cozy Study Room"
        case .matchaCafe: "Matcha Café"
        case .rainyWindow: "Rainy Window"
        case .quietGarden: "Quiet Garden"
        case .nightStudy: "Night Study"
        case .minimal: "Minimal"
        }
    }

    public var detail: String {
        switch self {
        case .cozyStudy: "A desk, a lamp and a plant that grows while you work."
        case .matchaCafe: "A corner table. Steam rises from the cup."
        case .rainyWindow: "Rain on the glass and slow clouds."
        case .quietGarden: "Leaves, light and a vine that creeps up the wall."
        case .nightStudy: "A sunset that slides into night."
        case .minimal: "Just you, Milo and the clock."
        }
    }

    public var symbolName: String {
        switch self {
        case .cozyStudy: "lamp.desk"
        case .matchaCafe: "cup.and.saucer"
        case .rainyWindow: "cloud.rain"
        case .quietGarden: "leaf"
        case .nightStudy: "moon.stars"
        case .minimal: "circle"
        }
    }

    /// What Milo is doing in this place while the timer runs.
    public var activity: FocusMiloActivity {
        switch self {
        case .cozyStudy, .nightStudy: .studying
        case .matchaCafe: .typing
        case .rainyWindow, .quietGarden: .reading
        case .minimal: .still
        }
    }

    public var suggestedSound: AmbientSound {
        switch self {
        case .cozyStudy: .silence
        case .matchaCafe: .brownNoise
        case .rainyWindow: .rain
        case .quietGarden: .whiteNoise
        case .nightStudy: .brownNoise
        case .minimal: .silence
        }
    }

    /// Environments that start unlocked. The rest are earned as shared rewards (`FocusRewards`), never lost.
    public var isUnlockedByDefault: Bool {
        switch self {
        case .cozyStudy, .minimal, .rainyWindow: true
        case .matchaCafe, .quietGarden, .nightStudy: false
        }
    }
}

public enum FocusMiloActivity: String, Sendable, Codable, Hashable {
    case studying
    case typing
    case reading
    case still
}

/// Ambient sound the person can opt into. Never starts by itself. These are generated on the device (no recordings are
/// bundled), so there is nothing to license. Café and forest recordings would need licensed audio and are not offered yet.
public enum AmbientSound: String, Sendable, Codable, CaseIterable, Identifiable, Hashable {
    case silence
    case rain
    case brownNoise
    case whiteNoise

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .silence: "Silence"
        case .rain: "Rain"
        case .brownNoise: "Brown noise"
        case .whiteNoise: "White noise"
        }
    }

    public var symbolName: String {
        switch self {
        case .silence: "speaker.slash"
        case .rain: "cloud.rain"
        case .brownNoise: "waveform"
        case .whiteNoise: "waveform.path"
        }
    }
}

/// How far through the session the scene is, from 0 to 1, in steps coarse enough that the picture changes rarely: a
/// sunset darkens, a plant grows, rain thickens. Redrawn on the minute, not every frame, to save battery.
public struct FocusScene: Sendable, Hashable {
    public let environment: FocusEnvironment
    /// 0 at the start of a focus block, 1 at its end.
    public let progress: Double
    public let isBreak: Bool

    public init(environment: FocusEnvironment, progress: Double, isBreak: Bool) {
        self.environment = environment
        self.progress = min(max(progress, 0), 1)
        self.isBreak = isBreak
    }

    /// Eight steps through the block.
    public var stage: Int {
        min(7, Int(progress * 8))
    }

    /// 0 (full day) to 1 (night) for scenes with a sky.
    public var dusk: Double {
        switch environment {
        case .nightStudy: min(1, 0.35 + progress * 0.65)
        case .rainyWindow: 0.25 + progress * 0.2
        case .cozyStudy, .matchaCafe: progress * 0.3
        case .quietGarden, .minimal: 0
        }
    }

    /// 0 to 1: how grown the plant or vine is.
    public var growth: Double {
        isBreak ? 1 : progress
    }
}
