import Foundation

/// The prefilled problem report (Settings › Support › Report a problem). It carries only what helps place the
/// problem: the app's version and build, the iOS version and the device model. Never a name, email, account id,
/// logs, goals, Health or location data. The person writes the rest.
public struct ProblemReport: Sendable, Hashable {
    public static let subject = "InIt problem report"

    public let appVersion: String
    public let build: String
    public let systemVersion: String
    public let deviceModel: String

    public init(appVersion: String, build: String, systemVersion: String, deviceModel: String) {
        self.appVersion = appVersion
        self.build = build
        self.systemVersion = systemVersion
        self.deviceModel = deviceModel
    }

    /// The report for this device.
    public static func current(buildInfo: BuildInfo) -> ProblemReport {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return ProblemReport(
            appVersion: buildInfo.version,
            build: buildInfo.build,
            systemVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            deviceModel: hardwareModel()
        )
    }

    /// The hardware identifier (for example "iPhone17,3"); on the simulator, the simulated one.
    static func hardwareModel() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty {
            return simulated
        }
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return machine.isEmpty ? "Unknown" : machine
    }

    public var body: String {
        """
        What happened, and what did you expect?


        ---
        App version: \(appVersion)
        Build: \(build)
        iOS version: \(systemVersion)
        Device model: \(deviceModel)
        """
    }

    /// A `mailto:` link with the subject and body, for when Mail can't compose in the app.
    public func mailtoURL(to address: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: Self.subject), URLQueryItem(name: "body", value: body)]
        return components.url
    }
}
