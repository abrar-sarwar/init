#if DEBUG
    import InItCore
    import InItDesignSystem
    import SwiftUI
    #if canImport(UIKit)
        import UIKit
    #endif

    /// Isolated previews of circle pictures and the screens around them. Everything here runs on
    /// throw-away in-memory circles and a temporary media folder: real circles are never touched.
    @MainActor
    struct CircleIdentityPreviewLab: View {
        @Environment(\.colors) private var colors
        @State private var sheet: Sheet?

        private enum Sheet: String, Identifiable {
            case creation
            case owner
            case unauthorized
            case failedUpload
            case celebration
            case crop
            var id: String {
                rawValue
            }
        }

        var body: some View {
            List {
                Section("Pictures") {
                    NavigationLink("Gallery: light and dark") { CircleIdentityGallery() }
                        .accessibilityIdentifier("developer.circleIdentity.gallery")
                }
                Section("Screens") {
                    row("Circle creation", .creation)
                    row("Image cropping", .crop)
                    row("Failed image upload", .failedUpload)
                    row("Creation animation", .celebration)
                    row("Owner editing", .owner)
                    row("Unauthorized editing (member)", .unauthorized)
                }
                Section {
                    Text(
                        "Single-member and multi-member living pods are under “Circle overview” above. The picture and the pod are separate."
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
            }
            .navigationTitle("Circle identity")
            .sheet(item: $sheet) { item in
                switch item {
                case .creation:
                    let env = PreviewEnvironment.make()
                    CircleEditorView(
                        viewModel: CircleEditorViewModel(dependencies: env.dependencies),
                        dependencies: env.dependencies,
                        onSaved: { _ in }
                    )
                case .owner:
                    let env = PreviewEnvironment.make(role: .owner)
                    CircleEditorView(
                        viewModel: CircleEditorViewModel(dependencies: env.dependencies, circle: env.circle),
                        onSaved: { _ in }
                    )
                case .unauthorized:
                    let env = PreviewEnvironment.make(role: .member)
                    CircleEditorView(
                        viewModel: CircleEditorViewModel(dependencies: env.dependencies, circle: env.circle),
                        onSaved: { _ in }
                    )
                case .failedUpload:
                    let env = PreviewEnvironment.make(failingMedia: true)
                    CircleIdentityEditorView(
                        viewModel: CircleIdentityEditorViewModel(
                            identity: .default, circleName: "Page Turners", circleID: nil,
                            media: env.dependencies.media, ownerID: env.dependencies.currentUserID
                        ),
                        onDone: { _ in }
                    )
                case .celebration:
                    CircleCelebrationHost()
                case .crop:
                    #if canImport(UIKit)
                        CircleCropView(
                            image: PreviewEnvironment.sampleImage(),
                            circleName: "Page Turners",
                            isBusy: false,
                            onUse: { _ in },
                            onCancel: {}
                        )
                    #endif
                }
            }
        }

        private func row(_ title: String, _ item: Sheet) -> some View {
            Button(title) { sheet = item }.accessibilityIdentifier("developer.circleIdentity.\(item.rawValue)")
        }
    }

    private struct CircleCelebrationHost: View {
        @Environment(\.dismiss) private var dismiss
        var body: some View {
            NavigationStack {
                CircleCreatedCelebrationView(
                    circle: InItCore.Circle(name: "Page Turners", ownerID: UserID()),
                    inviteCode: "READ42",
                    onEnter: { dismiss() },
                    onClose: { dismiss() }
                )
            }
        }
    }

    struct CircleIdentityGallery: View {
        @Environment(\.colors) private var colors

        private var samples: [(String, CircleIdentity)] {
            var list: [(String, CircleIdentity)] = [
                ("Default pea pod", .default),
                ("Initials", CircleIdentity(kind: .initials, backgroundColorID: "forest", foregroundColorID: "pea", patternID: "rings")),
                ("Missing photo (falls back)", .image(url: URL(fileURLWithPath: "/nonexistent/circle.jpg"))),
            ]
            #if canImport(UIKit)
                if let url = PreviewEnvironment.sampleImageURL() {
                    list.insert(("Uploaded photo", .image(url: url)), at: 1)
                }
            #endif
            return list
        }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    ForEach(["light", "dark"], id: \.self) { mode in
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            Text(mode == "light" ? "Light" : "Dark").font(Typography.headline)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: Spacing.md)], spacing: Spacing.md) {
                                ForEach(samples, id: \.0) { sample in
                                    VStack(spacing: Spacing.xs) {
                                        CircleAvatar(identity: sample.1, name: "Page Turners", size: .large)
                                        Text(sample.0).font(Typography.caption).multilineTextAlignment(.center)
                                    }
                                }
                                ForEach(CircleEmblemCatalog.emblems) { emblem in
                                    VStack(spacing: Spacing.xs) {
                                        CircleAvatar(
                                            identity: CircleIdentity(
                                                kind: .emblem, emblemID: emblem.id, backgroundColorID: "forest",
                                                foregroundColorID: "cream", patternID: emblem.id == "star" ? "rays" : nil
                                            ),
                                            name: emblem.name, size: .large
                                        )
                                        Text(emblem.name).font(Typography.caption)
                                    }
                                }
                            }
                            HStack(spacing: Spacing.md) {
                                ForEach([CircleAvatar.Size.tiny, .small, .row, .medium], id: \.rawValue) { size in
                                    CircleAvatar(identity: .default, name: "Size", size: size)
                                }
                            }
                        }
                        .padding(Spacing.md)
                        .background(colors.background)
                        .environment(\.colorScheme, mode == "light" ? .light : .dark)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    }
                }
                .padding(Spacing.screenMargin)
            }
            .navigationTitle("Circle pictures")
        }
    }

    /// Throw-away dependencies for one preview.
    @MainActor
    enum PreviewEnvironment {
        struct Made {
            let dependencies: AppDependencies
            let circle: InItCore.Circle
        }

        struct PreviewMedia: MediaRepository {
            let directory: URL
            let fails: Bool

            func store(_ data: Data, kind _: MediaKind, fileExtension: String, ownerID _: UserID) async throws -> URL {
                if fails {
                    throw MediaError.storageFailed
                }
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent("\(UUID().uuidString).\(fileExtension)")
                try data.write(to: url)
                return url
            }

            func delete(_ url: URL) async {
                try? FileManager.default.removeItem(at: url)
            }
        }

        static func make(role: CircleMembershipRole? = nil, failingMedia: Bool = false) -> Made {
            let me = UserID()
            let ownerID = role == .member ? UserID() : me
            let circle = InItCore.Circle(name: "Page Turners", tagline: "A few pages, most days", ownerID: ownerID)
            let book = PreviewCircles()
            let isolated = DashboardPreview.previewDependencies(user: me, circles: book)
            var deps = isolated
            deps.media = PreviewMedia(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent("circle-identity-preview"),
                fails: failingMedia
            )
            if let role {
                Task { await book.add(circle, members: [(ownerID, .owner)] + (role == .owner ? [] : [(me, role)])) }
            }
            return Made(dependencies: deps, circle: circle)
        }

        #if canImport(UIKit)
            static func sampleImage() -> UIImage {
                let size = CGSize(width: 800, height: 600)
                return UIGraphicsImageRenderer(size: size).image { _ in
                    UIColor(red: 0.89, green: 0.95, blue: 0.84, alpha: 1).setFill()
                    UIRectFill(CGRect(origin: .zero, size: size))
                    UIColor(red: 0.12, green: 0.30, blue: 0.21, alpha: 1).setFill()
                    UIBezierPath(ovalIn: CGRect(x: 120, y: 160, width: 420, height: 300)).fill()
                    UIColor(red: 0.65, green: 0.84, blue: 0.37, alpha: 1).setFill()
                    UIBezierPath(ovalIn: CGRect(x: 480, y: 80, width: 200, height: 200)).fill()
                }
            }

            static func sampleImageURL() -> URL? {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("circle-sample.jpg")
                if !FileManager.default.fileExists(atPath: url.path) {
                    try? sampleImage().jpegData(compressionQuality: 0.8)?.write(to: url)
                }
                return url
            }
        #endif
    }
#endif
