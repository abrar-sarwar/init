import InItCore
import InItDesignSystem
import SwiftUI

/// The personal activity log: every record, newest first, with filters and corrections.
/// Pushed from Today inside its navigation stack.
@MainActor
public struct ActivityLogView: View {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var body: some View {
        Text("Activity")
    }
}
