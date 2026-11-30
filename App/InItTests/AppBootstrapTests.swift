import InItComposition
import XCTest

/// App-level smoke tests. These run inside the iOS app host via Xcode; the detailed behaviour is
/// covered by Swift Testing suites in Packages/InItKit.
final class AppBootstrapTests: XCTestCase {
    func testDevelopmentBundleBootsOffline() {
        let result = AppContainer.bootstrap(values: [ConfigurationKey.environment: "development"])
        guard case let .ready(container) = result else {
            return XCTFail("Expected a ready container")
        }
        XCTAssertFalse(container.configuration.hasBackend)
        XCTAssertEqual(container.dependencies.buildInfo.backendDescription, "Local development store")
    }

    func testMainBundleConfigurationIsLoadable() {
        // Whatever xcconfig produced this bundle, bootstrap must resolve to a decision.
        switch AppContainer.bootstrap(bundle: .main) {
        case .ready: break
        case let .failed(error): XCTFail("Bundle configuration failed: \(error.description)")
        }
    }

    func testFiveTabs() {
        XCTAssertEqual(AppTab.allCases.count, 5)
    }

    /// Regression: with InItCore linked twice, these casts fail only inside the app binary.
    func testTypedErrorsAndCapabilitiesSurviveInTheAppBinary() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("app-\(UUID().uuidString)")
        guard case let .ready(container) = AppContainer
            .bootstrap(values: [ConfigurationKey.environment: "development"], storeDirectory: dir) else {
            return XCTFail("Expected a ready container")
        }
        XCTAssertNotNil(container.dependencies.circleManager)
        XCTAssertTrue(container.dependencies.circles is any CircleManaging)
        do {
            _ = try await container.dependencies.auth.signIn(email: "nobody@example.com", password: "password123")
            XCTFail("expected invalid credentials")
        } catch let error as AuthError {
            XCTAssertEqual(error, .invalidCredentials)
        }
    }
}
