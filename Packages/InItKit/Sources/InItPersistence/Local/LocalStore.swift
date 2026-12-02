import Foundation

/// JSON-file persistence for the development/offline backend. One file per key, atomic writes.
/// Not a cache of a remote: in development without Supabase this IS the data store, so it survives
/// relaunches. Never used when a backend is configured.
public actor LocalStore {
    public let directory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL) {
        self.directory = directory
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Default location inside Application Support, namespaced per environment.
    public static func defaultDirectory(namespace: String = "development") -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default
            .temporaryDirectory
        return base.appendingPathComponent("InIt", isDirectory: true).appendingPathComponent(namespace, isDirectory: true)
    }

    /// Files are encrypted at rest with the strongest protection class on a device. That class is an
    /// iOS-device feature: on a Mac (package tests) and in the simulator it makes every write fail
    /// while the Mac's screen is locked, so there the write is only atomic.
    public static var writeOptions: Data.WritingOptions {
        #if os(iOS) && !targetEnvironment(simulator)
            [.atomic, .completeFileProtection]
        #else
            [.atomic]
        #endif
    }

    public func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        let url = directory.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    /// - Parameter excludedFromBackup: set for data that must never leave the device, even inside
    ///   an iCloud or computer backup (raw location visits).
    public func save<T: Encodable>(_ value: T, key: String, excludedFromBackup: Bool = false) {
        var url = directory.appendingPathComponent("\(key).json")
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: Self.writeOptions)
        if excludedFromBackup {
            // An atomic write replaces the file, so the flag has to be set again every time.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    public func remove(key: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(key).json"))
    }

    /// Removes every file whose key starts with `prefix` (per-account files such as `inbox-<user>-<circle>`).
    public func remove(keysWithPrefix prefix: String) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Where user media (avatars, banners, clips) is kept.
    public nonisolated var mediaDirectory: URL {
        let url = directory.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
