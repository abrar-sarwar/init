import InItDesignSystem
import SwiftUI

/// How this person's part gets counted on this device: by itself (when something here can) or by hand.
/// The choice stays on the device; the group only ever sees the day's result.
struct CountingChoice: View {
    /// Plain words for the automatic option, e.g. "Counts your steps by itself." `nil` when nothing can.
    let description: String?
    @Binding var automatic: Bool
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("How it gets counted").font(Typography.label).foregroundStyle(colors.textSecondary)
            if let description {
                Picker("How it gets counted", selection: $automatic) {
                    Text("By itself").tag(true)
                    Text("By hand").tag(false)
                }
                .pickerStyle(.segmented)
                Text(automatic ? "\(description) Only each day's result is shared." : "You check in yourself, whenever you like.")
                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
            } else {
                Text("You check in yourself, whenever you like.").font(Typography.callout).foregroundStyle(colors.textSecondary)
            }
        }
    }
}
