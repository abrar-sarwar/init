import Foundation
import InItCore
#if os(iOS) && canImport(MetricKit)
    import MetricKit
#endif

extension DeviceContext {
    /// This device and build, for feedback and diagnostics. Model identifier only (e.g. "iPhone15,3"), never the name.
    static func current(appVersion: String, build: String) -> DeviceContext {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
            let os = "iOS"
        #else
            let os = "macOS"
        #endif
        return DeviceContext(
            appVersion: appVersion,
            build: build,
            osVersion: "\(os) \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            deviceModel: machine.isEmpty ? "unknown" : machine
        )
    }
}

#if os(iOS) && canImport(MetricKit)
    /// Receives Apple's crash and hang reports. MetricKit delivers them on the next launch after the event (not live),
    /// so a crash reaches the owner once the person opens the app again and is signed in.
    final class MetricKitCollector: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
        private let reporter: DiagnosticsReporter
        private nonisolated(unsafe) static var installed: MetricKitCollector?

        /// One subscriber for the process; a new container (sign-in changes) replaces it.
        static func install(reporter: DiagnosticsReporter) {
            installed = MetricKitCollector(reporter: reporter)
        }

        init(reporter: DiagnosticsReporter) {
            self.reporter = reporter
            super.init()
            MXMetricManager.shared.add(self)
        }

        deinit {
            MXMetricManager.shared.remove(self)
        }

        func didReceive(_ payloads: [MXDiagnosticPayload]) {
            var found: [(DiagnosticKind, String, String)] = []
            for payload in payloads {
                for crash in payload.crashDiagnostics ?? [] {
                    found.append((.crash, "metrickit.crash", String(decoding: crash.jsonRepresentation(), as: UTF8.self)))
                }
                for hang in payload.hangDiagnostics ?? [] {
                    found.append((.hang, "metrickit.hang", String(decoding: hang.jsonRepresentation(), as: UTF8.self)))
                }
            }
            guard !found.isEmpty else { return }
            let reporter = reporter
            Task {
                for (kind, area, detail) in found {
                    await reporter.record(kind, area: area, detail: detail)
                }
            }
        }
    }
#endif
