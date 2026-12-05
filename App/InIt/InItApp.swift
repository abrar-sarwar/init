import InItComposition
import InItDesignSystem
import InItFeatures
import InItPersistence
import SwiftUI

/// Application entry point. Deliberately thin: composition lives in `InItComposition`,
/// navigation in `InItFeatures`, and this file only decides what the first scene shows.
@main
struct InItApp: App {
    /// Sets the notification delegate at launch (so a tap that launched the app is routed) and receives the push token.
    @UIApplicationDelegateAdaptor(InItAppDelegate.self) private var appDelegate
    private let bootstrap: BootstrapResult

    init() {
        // UI tests and demos can start from an empty local store. Debug builds only.
        #if DEBUG
            if CommandLine.arguments.contains("--reset-local-store") {
                try? FileManager.default.removeItem(at: LocalStore.defaultDirectory(namespace: "development"))
            }
        #endif
        bootstrap = AppContainer.bootstrap()
    }

    var body: some Scene {
        WindowGroup {
            switch bootstrap {
            case let .ready(container):
                RootView(dependencies: container.dependencies)
                    .theme(.matcha)
                    .appearancePreference()
                    .onOpenURL { AppContainer.handleOpenURL($0) }
            case let .failed(error):
                ConfigurationFailureView(message: error.description)
                    .theme(.matcha)
                    .appearancePreference()
            }
        }
    }
}
