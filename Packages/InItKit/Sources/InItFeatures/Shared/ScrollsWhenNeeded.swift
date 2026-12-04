import SwiftUI

/// A screen laid out to fill the height it is given (spacers keep its actions at the bottom) that
/// scrolls instead of spilling past the top and bottom edges when its content is taller: a compact
/// phone, a large text size, an extra notice. When everything fits it does not scroll or bounce.
struct ScrollsWhenNeeded<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content.frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
