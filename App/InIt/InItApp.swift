import InItComposition
import InItDesignSystem
import InItFeatures
import SwiftUI

/// Application entry point. Deliberately thin: composition lives in `InItComposition`,
/// navigation in `InItFeatures`, and this file only decides what the first scene shows.
@main
struct InItApp: App {
    private let bootstrap = AppContainer.bootstrap()

    var body: some Scene {
        WindowGroup {
            switch bootstrap {
            case let .ready(container):
                RootTabView(dependencies: container.dependencies)
                    .theme(.matcha)
            case let .failed(error):
                ConfigurationFailureView(message: error.description)
                    .theme(.matcha)
            }
        }
    }
}
