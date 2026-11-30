import InItComposition
import InItConfiguration
import InItFeatures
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
        XCTAssertEqual(container.dependencies.buildInfo.backendDescription, "Offline fixtures")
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
}
