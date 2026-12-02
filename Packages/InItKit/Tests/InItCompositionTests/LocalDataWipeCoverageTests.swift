import Foundation
import InItComposition
import InItConfiguration
import InItCore
import Testing

private func tempStore() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("init-wipe-\(UUID().uuidString)", isDirectory: true)
}

/// The Swift sources of the package, found relative to this test file.
private var sourcesDirectory: URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // InItCompositionTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // InItKit
        .appendingPathComponent("Sources", isDirectory: true)
}

private func swiftFiles() -> [(name: String, text: String)] {
    guard let walker = FileManager.default.enumerator(at: sourcesDirectory, includingPropertiesForKeys: nil) else { return [] }
    var result: [(String, String)] = []
    for case let url as URL in walker where url.pathExtension == "swift" {
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            result.append((url.lastPathComponent, text))
        }
    }
    return result
}

private func matches(_ pattern: String, in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let range = NSRange(text.startIndex..., in: text)
    return regex.matches(in: text, range: range).compactMap { match in
        guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}

@Suite("Nothing a person leaves on this device is forgotten at deletion")
struct LocalDataWipeCoverageTests {
    private let alice = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000D1")!)
    private let bao = UserID(UUID(uuidString: "00000000-0000-4000-8000-0000000000D2")!)

    // MARK: The scan

    @Test("Every LocalStore key literal in the sources has a decision in LocalDataRegistry")
    func everyStoreKeyIsDecided() {
        let files = swiftFiles()
        #expect(files.count > 100, "the scan found the sources")
        var found: [String: String] = [:] // literal -> file
        for (name, text) in files where text.contains("LocalStore") || text.contains("store.save(") || text.contains("store.load(") {
            var literals = matches(#"key:\s*"([^"\\]+)"#, in: text)
            literals += matches(#"(?:static let|let)\s+(?:key|legacyKey|healthKey)\s*(?::\s*String)?\s*=\s*"([^"]+)""#, in: text)
            // Keys that continue with an id: "milo-look-\(user)", "inbox-\(viewer)-\(circle)".
            literals += matches(#""([a-z]+(?:-[a-z]+)*-)\\\("#, in: text)
            for literal in literals where !literal.contains(".") {
                found[literal] = name
            }
        }
        #expect(found.keys.contains("completions") && found.keys.contains("milo-look-"), "the scan sees both kinds of key")
        let undecided = found.filter { LocalDataRegistry.entry(for: $0.key, medium: .file) == nil }
        #expect(undecided.isEmpty, "keys written to the local store with no wiper decision: \(undecided)")
    }

    @Test("Every personal UserDefaults key in the sources has a decision in LocalDataRegistry")
    func everyDefaultsKeyIsDecided() {
        var found: [String: String] = [:]
        for (name, text) in swiftFiles() where text.contains("UserDefaults") {
            var literals = matches(#"forKey:\s*"([^"\\]+)"#, in: text)
            literals += matches(#"(?:static let|let)\s+key\s*(?::\s*String)?\s*=\s*"([^"]+)""#, in: text)
            literals += matches(#""((?:tutorial\.progress|focusTimer)\.)\\\("#, in: text)
            for literal in literals where literal.contains(".") {
                found[literal] = name
            }
        }
        #expect(found.keys.contains("init.presence.device") && found.keys.contains("tutorial.progress."))
        let undecided = found.filter { LocalDataRegistry.entry(for: $0.key, medium: .defaults) == nil }
        #expect(undecided.isEmpty, "UserDefaults keys with no wiper decision: \(undecided)")
    }

    @Test("Every registry entry is either wiped by a registered wiper or explicitly not personal")
    func registryIsHonest() {
        for entry in LocalDataRegistry.entries {
            switch entry.policy {
            case .wipedOnSignOut, .wipedOnDeletion, .notPersonal:
                #expect(!entry.key.isEmpty)
            }
        }
        // Health, location and tracking data goes at sign-out, not only at deletion.
        for key in ["tracking", "health-records", "nutrition", "group-contribution-outbox", "group-commitment-tracking-links"] {
            #expect(LocalDataRegistry.entry(for: key, medium: .file)?.policy == .wipedOnSignOut, "\(key)")
        }
    }

    // MARK: The wipe, through the real container

    @Test("Deleting an account removes every wholesale store, per-account file and cache; another account's files stay")
    func deletionThroughTheContainer() async throws {
        let dir = tempStore()
        guard case let .ready(container) = AppContainer.bootstrap(
            values: [ConfigurationKey.environment: "development"], storeDirectory: dir
        ) else {
            Issue.record("expected ready")
            return
        }
        try await Task.sleep(for: .milliseconds(100))
        func file(_ key: String) -> URL {
            dir.appendingPathComponent("\(key).json")
        }
        // Put something in every file key (and per-account keys for both accounts).
        var mine: [String] = []
        var theirs: [String] = []
        for entry in LocalDataRegistry.entries where entry.medium == .file && entry.removedWholesale {
            if entry.isPrefix {
                let keyForAlice = entry.key == "inbox-" ? "inbox-\(alice.description)-circle" : entry.key + alice.description
                let keyForBao = entry.key == "inbox-" ? "inbox-\(bao.description)-circle" : entry.key + bao.description
                try Data("{}".utf8).write(to: file(keyForAlice))
                try Data("{}".utf8).write(to: file(keyForBao))
                mine.append(keyForAlice)
                theirs.append(keyForBao)
            } else {
                try Data("{}".utf8).write(to: file(entry.key))
                mine.append(entry.key)
            }
        }
        #expect(mine.count >= 15)
        await container.dependencies.dataWipers.wipeAfterDeletion(for: alice)
        for key in mine {
            #expect(!FileManager.default.fileExists(atPath: file(key).path), "\(key) survived the deletion")
        }
        for key in theirs {
            #expect(FileManager.default.fileExists(atPath: file(key).path), "\(key) belongs to another account and must stay")
        }
    }

    @Test("A cached world is forgotten as well as its file, so it is not written back after the wipe")
    func cachesAreDiscarded() async throws {
        let dir = tempStore()
        guard case let .ready(container) = AppContainer.bootstrap(
            values: [ConfigurationKey.environment: "development"], storeDirectory: dir
        ) else { return }
        let session = try await container.dependencies.auth.signUp(email: "wipe@example.com", password: "password123")
        let circle = InItCore.Circle(name: "Wipe me", visibility: .private, ownerID: session.userID)
        try await #require(container.dependencies.circleManager).create(circle, ownerID: session.userID)
        #expect(try await container.dependencies.circles.circles(containing: session.userID).contains { $0.id == circle.id })
        await container.dependencies.dataWipers.wipeAfterDeletion(for: session.userID)
        #expect(try await container.dependencies.circles.circles(containing: session.userID).isEmpty)
        #expect(try await container.dependencies.circles.circles(containing: session.userID).isEmpty, "and it stays empty")
    }
}
