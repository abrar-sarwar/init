// swift-tools-version: 6.0
// InItKit — the modular core of the InIt iOS app.
//
// Module dependency graph (arrows point at dependencies):
//
//   InItComposition ─▶ InItFeatures ─▶ InItDesignSystem
//                           ├────────▶ InItNotificationUI ─▶ InItCore, InItDesignSystem
//                           │          (also linked alone by the two notification extensions)
//         │                 │
//         │                 └────────▶ InItFixtures ─▶ InItCore
//         ├───────▶ InItSupabase ─▶ InItCore, InItConfiguration, supabase-swift
//         ├───────▶ InItPersistence ─▶ InItCore (SwiftData)
//         ├───────▶ InItTracking ─▶ InItCore (HealthKit, Core Location, MapKit; iOS only)
//         └───────▶ InItConfiguration
//
// InItCore (domain + progression engine) depends on Foundation only. It must never import
// SwiftUI, SwiftData, Supabase, HealthKit or any AI provider.
//
// The package also declares macOS so the whole stack type-checks and tests with plain
// `swift test` on a Mac without Xcode. The shipping product is the iOS app target.
import PackageDescription

let package = Package(
    name: "InItKit",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "InItCore", targets: ["InItCore"]),
        .library(name: "InItConfiguration", targets: ["InItConfiguration"]),
        .library(name: "InItDesignSystem", targets: ["InItDesignSystem"]),
        .library(name: "InItPersistence", targets: ["InItPersistence"]),
        .library(name: "InItSupabase", targets: ["InItSupabase"]),
        .library(name: "InItFixtures", targets: ["InItFixtures"]),
        .library(name: "InItFeatures", targets: ["InItFeatures"]),
        .library(name: "InItComposition", targets: ["InItComposition"]),
        // Linked by the notification service and content extensions: the art and expanded views, nothing else.
        .library(name: "InItNotificationUI", targets: ["InItNotificationUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/supabase/supabase-swift.git", from: "2.0.0"),
        .package(url: "https://github.com/google/GoogleSignIn-iOS.git", from: "9.0.0"),
    ],
    targets: [
        // MARK: Domain

        .target(
            name: "InItCore",
            dependencies: [],
            swiftSettings: strictSettings
        ),
        .target(
            name: "InItConfiguration",
            dependencies: [],
            swiftSettings: strictSettings
        ),

        // MARK: Presentation

        .target(
            name: "InItDesignSystem",
            dependencies: [],
            swiftSettings: strictSettings
        ),
        // Notification art, the expanded view and the attachment maker, shared by the app and its notification
        // extensions. Extension-safe: no UIApplication, no app state, no networking beyond one checked image fetch.
        .target(
            name: "InItNotificationUI",
            dependencies: ["InItCore", "InItDesignSystem"],
            swiftSettings: strictSettings
        ),
        .target(
            name: "InItFeatures",
            dependencies: ["InItCore", "InItDesignSystem", "InItFixtures", "InItNotificationUI"],
            swiftSettings: strictSettings
        ),

        // MARK: Infrastructure

        .target(
            name: "InItPersistence",
            dependencies: ["InItCore"],
            swiftSettings: strictSettings
        ),
        .target(
            name: "InItSupabase",
            dependencies: [
                "InItCore",
                "InItConfiguration",
                .product(name: "Supabase", package: "supabase-swift"),
            ],
            swiftSettings: strictSettings
        ),
        // Native Google account selection (official SDK). iOS-only code behind canImport guards.
        .target(
            name: "InItGoogleAuth",
            dependencies: ["InItCore", .product(name: "GoogleSignIn", package: "GoogleSignIn-iOS")],
            swiftSettings: strictSettings
        ),
        // Device frameworks (HealthKit, Core Location, MapKit) behind InItCore protocols. iOS only.
        .target(
            name: "InItTracking",
            dependencies: ["InItCore"],
            swiftSettings: strictSettings
        ),
        .target(
            name: "InItFixtures",
            dependencies: ["InItCore"],
            swiftSettings: strictSettings
        ),

        // MARK: Composition root

        .target(
            name: "InItComposition",
            dependencies: [
                "InItCore",
                "InItConfiguration",
                "InItFeatures",
                "InItFixtures",
                "InItPersistence",
                "InItSupabase",
                "InItGoogleAuth",
                "InItTracking",
            ],
            swiftSettings: strictSettings
        ),

        // MARK: Tests

        .testTarget(name: "InItCoreTests", dependencies: ["InItCore", "InItFixtures"], swiftSettings: strictSettings),
        .testTarget(name: "InItConfigurationTests", dependencies: ["InItConfiguration"], swiftSettings: strictSettings),
        .testTarget(name: "InItDesignSystemTests", dependencies: ["InItDesignSystem"], swiftSettings: strictSettings),
        .testTarget(name: "InItPersistenceTests", dependencies: ["InItPersistence", "InItFixtures"], swiftSettings: strictSettings),
        .testTarget(
            name: "InItSupabaseTests",
            dependencies: ["InItSupabase", "InItPersistence", "InItFixtures"],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "InItFeaturesTests",
            dependencies: ["InItFeatures", "InItFixtures", "InItPersistence"],
            swiftSettings: strictSettings
        ),
        .testTarget(name: "InItCompositionTests", dependencies: ["InItComposition"], swiftSettings: strictSettings),
        .testTarget(name: "InItTrackingTests", dependencies: ["InItTracking"], swiftSettings: strictSettings),
    ]
)

var strictSettings: [SwiftSetting] {
    [
        .enableUpcomingFeature("ExistentialAny"),
    ]
}
