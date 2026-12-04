import Foundation
import InItDesignSystem
import Testing
#if canImport(AppKit)
    import AppKit
#endif

@Suite("Icon registry")
struct IconRegistryTests {
    @Test("Every registered icon is a plain SF Symbol name, never an emoji")
    func namesArePlain() {
        for icon in InItIcon.allCases {
            let name = icon.systemName
            #expect(!name.isEmpty)
            #expect(
                name.unicodeScalars.allSatisfy { $0.isASCII && !$0.properties.isEmojiPresentation },
                "\(icon) is not a symbol name: \(name)"
            )
        }
    }

    #if canImport(AppKit)
        @Test("Every registered icon exists in the system symbol set")
        func symbolsResolve() {
            for icon in InItIcon.allCases {
                #expect(
                    NSImage(systemSymbolName: icon.systemName, accessibilityDescription: nil) != nil,
                    "no SF Symbol named \(icon.systemName) for \(icon)"
                )
            }
        }
    #endif
}
