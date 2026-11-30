import Foundation
import InItCore

#if os(iOS) && canImport(CoreLocation)
    import CoreLocation

    /// Watches the places the user saved and writes arrivals/departures to the device-local visit log.
    /// Coordinates and visit times never leave `TrackingStore`.
    ///
    /// ⚠️ Uses "While Using" authorization, so visits are noticed while InIt is running. Detection
    /// with the app closed needs "Always" authorization plus the location background mode, which is
    /// deliberately not requested yet. Region events cannot be automated in the simulator; see
    /// docs/TRACKING.md for the real-device checklist.
    @MainActor
    public final class GymRegionMonitor: NSObject, GymAttendanceMonitoring {
        private let store: any TrackingStore
        private var manager: CLLocationManager?
        private var waiting: [CheckedContinuation<TrackingAuthorization, Never>] = []
        private var pending: Task<Void, Never>?
        private static let prefix = "init.gym."

        public nonisolated init(store: any TrackingStore) {
            self.store = store
            super.init()
        }

        private func locationManager() -> CLLocationManager {
            if let manager {
                return manager
            }
            let created = CLLocationManager()
            created.delegate = self
            manager = created
            return created
        }

        public func availability() async -> TrackingAvailability {
            CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
                ? .available
                : .unsupported(reason: "This device can't watch for saved places.")
        }

        private static func map(_ status: CLAuthorizationStatus) -> TrackingAuthorization {
            switch status {
            case .notDetermined: .notDetermined
            case .authorizedAlways, .authorizedWhenInUse: .authorized
            case .denied: .denied
            case .restricted: .restricted
            @unknown default: .notDetermined
            }
        }

        public func authorization() async -> TrackingAuthorization {
            Self.map(locationManager().authorizationStatus)
        }

        public func requestAuthorization() async -> TrackingAuthorization {
            let manager = locationManager()
            // Ask once. If the answer was no, the app points at Settings instead of asking again.
            guard manager.authorizationStatus == .notDetermined else { return Self.map(manager.authorizationStatus) }
            return await withCheckedContinuation { continuation in
                waiting.append(continuation)
                manager.requestWhenInUseAuthorization()
            }
        }

        public func monitor(_ locations: [GymLocation]) async {
            let manager = locationManager()
            for region in manager.monitoredRegions where region.identifier.hasPrefix(Self.prefix) {
                manager.stopMonitoring(for: region)
            }
            guard Self.map(manager.authorizationStatus) == .authorized,
                  CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
            for location in locations.prefix(GymSettings.maximumLocations) {
                let region = CLCircularRegion(
                    center: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
                    radius: min(max(location.radiusMeters, 100), manager.maximumRegionMonitoringDistance),
                    identifier: Self.prefix + location.id.uuidString
                )
                region.notifyOnEntry = true
                region.notifyOnExit = true
                manager.startMonitoring(for: region)
                // Catches "already there when monitoring started".
                manager.requestState(for: region)
            }
        }

        private func locationID(_ identifier: String) -> UUID? {
            guard identifier.hasPrefix(Self.prefix) else { return nil }
            return UUID(uuidString: String(identifier.dropFirst(Self.prefix.count)))
        }

        fileprivate func arrived(_ identifier: String, at date: Date) {
            guard let id = locationID(identifier) else { return }
            enqueue { store in await store.recordArrival(locationID: id, at: date) }
        }

        fileprivate func departed(_ identifier: String, at date: Date) {
            guard let id = locationID(identifier) else { return }
            enqueue { store in await store.recordDeparture(locationID: id, at: date) }
        }

        fileprivate func leftAtUnknownTime(_ identifier: String) {
            guard let id = locationID(identifier) else { return }
            enqueue { store in await store.closeUncertainVisit(locationID: id) }
        }

        /// Arrivals and departures are applied one at a time, in the order the system reported them.
        private func enqueue(_ work: @escaping @Sendable (any TrackingStore) async -> Void) {
            let previous = pending
            let store = store
            pending = Task {
                await previous?.value
                await work(store)
            }
        }

        fileprivate func authorizationChanged(_ status: CLAuthorizationStatus) {
            guard status != .notDetermined else { return }
            let pending = waiting
            waiting = []
            pending.forEach { $0.resume(returning: Self.map(status)) }
        }
    }

    extension GymRegionMonitor: CLLocationManagerDelegate {
        public nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            let status = manager.authorizationStatus
            Task { @MainActor in self.authorizationChanged(status) }
        }

        public nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
            let identifier = region.identifier
            let date = Date()
            Task { @MainActor in self.arrived(identifier, at: date) }
        }

        public nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
            let identifier = region.identifier
            let date = Date()
            Task { @MainActor in self.departed(identifier, at: date) }
        }

        public nonisolated func locationManager(
            _ manager: CLLocationManager,
            didDetermineState state: CLRegionState,
            for region: CLRegion
        ) {
            let identifier = region.identifier
            let date = Date()
            switch state {
            case .inside:
                Task { @MainActor in self.arrived(identifier, at: date) }
            case .outside:
                // We missed the exit, so we don't know when it happened: close without credit.
                Task { @MainActor in self.leftAtUnknownTime(identifier) }
            case .unknown:
                break
            @unknown default:
                break
            }
        }
    }
#endif
