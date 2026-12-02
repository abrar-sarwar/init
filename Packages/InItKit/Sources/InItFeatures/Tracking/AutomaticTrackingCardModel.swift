import Foundation
import InItCore
import Observation

/// What the "Automatically tracked" card says, as plain values. Built by `make`, which is pure, so
/// every wording and state is testable without a view.
public struct AutomaticTrackingCardState: Equatable, Sendable {
    public enum Connection: Equatable, Sendable {
        case connected
        case notConnected
        /// Denied or restricted in the system. Only Settings can change it.
        case accessOff
        /// The person disconnected this integration in InIt.
        case turnedOff
        case unavailable(String)
        case sample

        public var text: String {
            switch self {
            case .connected: "Connected"
            case .notConnected: "Not connected yet"
            case .accessOff: "Access is off in Settings"
            case .turnedOff: "Disconnected"
            case let .unavailable(reason): reason
            case .sample: "Using sample data (development)"
            }
        }

        public var isGood: Bool {
            self == .connected || self == .sample
        }
    }

    public enum Tracking: Equatable, Sendable {
        /// Updating this goal on its own.
        case tracking
        /// On, and connected, but nothing has been read yet. Health can lag behind a watch.
        case waitingForFirstReading
        /// Check-ins by hand only.
        case off

        public var text: String {
            switch self {
            case .tracking: "Updating this goal for you"
            case .waitingForFirstReading: "On. Waiting for the first reading"
            case .off: "Off. Check in by hand any time"
            }
        }
    }

    public struct Choice: Equatable, Sendable, Identifiable {
        public let id: TrackingSourceID
        public let title: String
        public let symbolName: String
        public let isRecommended: Bool
    }

    public let sourceID: TrackingSourceID
    public let title: String
    public let symbolName: String
    /// `TrackingRegistry.permissionReason`: plain words, never the framework's name.
    public let explanation: String
    public let connection: Connection
    public let tracking: Tracking
    public let lastSync: Date?
    public let choices: [Choice]
    public let isRecommended: Bool
    /// Whether the card should offer to open the system's settings for this source.
    public var offersSettingsLink: Bool {
        connection == .accessOff
    }

    public var canDisconnect: Bool {
        connection.isGood
    }

    public static func make(
        source: TrackingSource,
        status: TrackingCoordinator.SourceStatus?,
        isTracking: Bool,
        suitable: [TrackingSource]
    ) -> AutomaticTrackingCardState {
        let connection: Connection = if let status {
            if !status.isEnabled {
                .turnedOff
            } else if status.usingSampleData {
                .sample
            } else if case let .unsupported(reason) = status.availability {
                .unavailable(reason)
            } else {
                switch status.authorization {
                case .notDetermined: .notConnected
                case .authorized, .requested: .connected
                case .denied, .restricted: .accessOff
                case let .unavailable(reason): .unavailable(reason)
                }
            }
        } else {
            .unavailable("Not available in this build")
        }
        let lastSync = status?.lastSuccessfulSync
        let tracking: Tracking = if !isTracking {
            .off
        } else if connection == .sample {
            .tracking
        } else if connection == .connected {
            lastSync == nil ? .waitingForFirstReading : .tracking
        } else {
            .off
        }
        let recommended = suitable.first?.id
        return AutomaticTrackingCardState(
            sourceID: source.id,
            title: source.title,
            symbolName: source.symbolName,
            explanation: source.permission == .none ? source.detail : TrackingRegistry.permissionReason(for: source.id),
            connection: connection,
            tracking: tracking,
            lastSync: lastSync,
            choices: suitable.map { Choice(id: $0.id, title: $0.title, symbolName: $0.symbolName, isRecommended: $0.id == recommended) },
            isRecommended: source.id == recommended
        )
    }
}

/// Drives the "Automatically tracked" card for one goal, in the editor (before the goal exists) and
/// on its detail screen (after). The host decides what a change means: the editor updates its draft,
/// the detail screen saves the goal. Nothing is asked of the system except from the buttons.
@MainActor
@Observable
public final class AutomaticTrackingCardModel {
    public private(set) var status: TrackingCoordinator.SourceStatus?
    public private(set) var source: TrackingSourceID?
    public private(set) var isTracking: Bool
    public private(set) var isBusy = false
    public private(set) var message: String?
    /// Sources that can feed this commitment, best first (`TrackingRegistry`).
    public var suitable: [TrackingSource] {
        didSet { reconcile() }
    }

    private let dependencies: AppDependencies
    private let onChange: @MainActor (_ isTracking: Bool, _ source: TrackingSourceID?) async -> Void

    public init(
        dependencies: AppDependencies,
        suitable: [TrackingSource],
        source: TrackingSourceID?,
        isTracking: Bool,
        onChange: @escaping @MainActor (_ isTracking: Bool, _ source: TrackingSourceID?) async -> Void
    ) {
        self.dependencies = dependencies
        self.suitable = suitable
        self.source = source
        self.isTracking = isTracking
        self.onChange = onChange
        reconcile()
    }

    /// What the card offers to switch between. A saved place (gym visits) is not an alternative to Health workouts:
    /// the two count together, and the gym has its own section on the goal. So while a Health reading fits, a
    /// location source is left out, unless it is what the goal is already tracked by.
    public static func choices(from suitable: [TrackingSource], keeping current: TrackingSourceID?) -> [TrackingSource] {
        guard suitable.contains(where: { $0.permission == .health }) else { return suitable }
        return suitable.filter { $0.permission != .location || $0.id == current }
    }

    private var coordinator: TrackingCoordinator {
        TrackingCoordinator(dependencies: dependencies)
    }

    /// The source the card is about: the chosen one if it still fits, otherwise the recommendation.
    private func reconcile() {
        if let source, suitable.contains(where: { $0.id == source }) {
            return
        }
        source = suitable.first?.id
    }

    /// Whether to show the card at all: only when the registry offers a source for this commitment.
    public var isOffered: Bool {
        !suitable.isEmpty
    }

    public var state: AutomaticTrackingCardState? {
        guard let source, let info = TrackingSource.source(source) else { return nil }
        return .make(source: info, status: status, isTracking: isTracking, suitable: suitable)
    }

    public func refresh() async {
        guard let source else {
            status = nil
            return
        }
        status = await coordinator.status(for: source)
    }

    /// Picks another source. If tracking is on, the goal moves to it.
    public func choose(_ id: TrackingSourceID) async {
        guard suitable.contains(where: { $0.id == id }), id != source else { return }
        source = id
        message = nil
        await refresh()
        if isTracking {
            await onChange(true, id)
        }
    }

    /// Turns tracking on with the chosen (or recommended) source, connecting it first if needed.
    public func turnOn() async {
        guard let source, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        let result = await coordinator.connect(source)
        await refresh()
        guard status?.isActive == true || result.mayHaveAccess else {
            isTracking = false
            message = switch result {
            case .denied, .restricted: "Access is off for InIt in Settings. Check-ins by hand count just the same."
            case let .unavailable(reason): reason
            default: "Not connected yet. Check-ins by hand count just the same."
            }
            await onChange(false, source)
            return
        }
        isTracking = true
        await onChange(true, source)
        await coordinator.sync()
        await refresh()
    }

    /// This goal goes back to check-ins by hand. The connection and history are untouched.
    public func useManual() async {
        isTracking = false
        message = nil
        await onChange(false, source)
    }

    /// Turns the integration off for every goal and for the app. History stays; the system's
    /// permission is unchanged, since only Settings can take that back.
    public func disconnect() async {
        guard let source else { return }
        await coordinator.disconnect(source)
        isTracking = false
        message = "Disconnected. Goals that used it keep their history and go back to check-ins by hand."
        await refresh()
        await onChange(false, source)
    }
}
