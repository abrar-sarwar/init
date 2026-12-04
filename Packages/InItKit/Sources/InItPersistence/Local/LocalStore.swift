import Foundation
import os

/// JSON-file persistence on the device. One file per key, atomic writes.
/// For several features (goals, check-ins, dashboard, focus history) this IS the only copy, even when a
/// backend is configured, so a file is never thrown away because it couldn't be read.
public actor LocalStore {
    private static let log = Logger(subsystem: "com.initapp.ios", category: "LocalStore")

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
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            // The caller will start from empty and soon save over this key. Move the unreadable file aside first,
            // so a decoding bug (a model change, a partial write) can never silently erase someone's data.
            quarantine(url, key: key)
            Self.log
                .error(
                    "Unreadable local file for key \(key, privacy: .public); kept aside: \(String(describing: error), privacy: .private)"
                )
            return nil
        }
    }

    /// Reads a key only if it decodes as `type`, leaving the file alone otherwise. For a store that tries a
    /// current format first and an older one next; the last attempt should use `load`, which keeps an
    /// unreadable file aside.
    public func loadIfDecodable<T: Decodable>(_ type: T.Type, key: String) -> T? {
        let url = directory.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    /// Removes every file set aside as unreadable (account deletion: they may hold the account's data).
    public func removeQuarantined() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.contains(".unreadable-") && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Files moved aside because they couldn't be decoded, newest last. Kept for recovery; never loaded.
    public func quarantined(key: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("\(key).unreadable-") }.sorted().map { directory.appendingPathComponent($0) }
    }

    private func quarantine(_ url: URL, key: String) {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let destination = directory.appendingPathComponent("\(key).unreadable-\(stamp).json")
        do {
            // A move keeps the file's backup exclusion, so Health files stay out of backups.
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            Self.log.error("Couldn't move unreadable file for key \(key, privacy: .public) aside")
        }
    }

    /// - Parameter excludedFromBackup: set for data that must never leave the device, even inside
    ///   an iCloud or computer backup (raw location visits).
    public func save<T: Encodable>(_ value: T, key: String, excludedFromBackup: Bool = false) {
        var url = directory.appendingPathComponent("\(key).json")
        let data: Data
        do {
            data = try encoder.encode(value)
            try data.write(to: url, options: Self.writeOptions)
        } catch {
            Self.log.error("Couldn't save local file for key \(key, privacy: .public): \(String(describing: error), privacy: .private)")
            return
        }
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
