import InItCore
import InItDesignSystem
import SwiftUI

/// Optional, private nutrition: today's meals, a daily target and what is left of it.
/// Pushed from Today inside its navigation stack.
@MainActor
public struct NutritionView: View {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var body: some View {
        Text("Nutrition")
    }
}
