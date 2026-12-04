import CoreImage.CIFilterBuiltins
import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
final class FindFriendsViewModel {
    enum Stage: Equatable {
        /// No InIt account on this build: nobody to find.
        case unavailable
        case needsPermission
        case denied
        case loading
        case results
        case noContacts
    }

    private(set) var stage: Stage = .loading
    private(set) var access: ContactsAccess = .notDetermined
    private(set) var matches: [ContactMatch] = []
    private(set) var unmatched: [DeviceContact] = []
    private(set) var settings: DiscoverySettings?
    private(set) var handle: String?
    private(set) var message: String?
    private let dependencies: AppDependencies

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    var onInIt: [ContactMatch] {
        matches.filter { $0.relationship == .none }
    }

    var existingFriends: [ContactMatch] {
        matches.filter { $0.relationship == .friends }
    }

    var pending: [ContactMatch] {
        matches.filter { $0.relationship == .incoming || $0.relationship == .outgoing }
    }

    func load() async {
        handle = await (try? dependencies.profiles.profile(for: dependencies.currentUserID))?.handle
        guard let matcher = dependencies.contactMatcher else {
            stage = .unavailable
            return
        }
        settings = try? await matcher.settings(viewer: dependencies.currentUserID)
        guard let book = dependencies.contactBook else {
            stage = .denied
            access = .unavailable
            return
        }
        access = await book.access()
        switch access {
        case .notDetermined: stage = .needsPermission
        case .denied, .restricted, .unavailable: stage = .denied
        case .authorized, .limited:
            // Access was given earlier; the person still starts the match themselves.
            if stage == .loading {
                stage = .needsPermission
            }
        }
    }

    /// The one moment the system is asked for Contacts: the person tapped "Find my friends".
    func findFriends() async {
        guard let book = dependencies.contactBook, let matcher = dependencies.contactMatcher else { return }
        access = await book.requestAccess()
        guard access.canRead else {
            stage = .denied
            return
        }
        stage = .loading
        let contacts = await book.contacts()
        guard !contacts.isEmpty else {
            stage = .noContacts
            return
        }
        let request = ContactNormalizer.request(for: contacts, callingCode: Self.callingCode)
        do {
            let rows = try await matcher.match(emails: request.emails, phones: request.phones, viewer: dependencies.currentUserID)
            let hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
            let result = ContactNormalizer.results(
                rows: rows.filter { !hidden.contains($0.profile.id) }, emailOwners: request.emailOwners, phoneOwners: request.phoneOwners,
                contacts: contacts, viewer: dependencies.currentUserID
            )
            matches = result.matches
            unmatched = result.unmatched
            message = nil
            stage = .results
        } catch let error as ContactDiscoveryError {
            message = error.errorDescription
            stage = .needsPermission
        } catch {
            message = "Couldn't check your contacts just now. Try again in a moment."
            stage = .needsPermission
        }
    }

    func add(_ match: ContactMatch) async {
        guard let friends = dependencies.friends else { return }
        do {
            try await friends.apply(
                match.relationship == .incoming ? .accept : .request,
                to: match.profile.id,
                viewer: dependencies.currentUserID
            )
            let relationship: ContactMatch.Relationship = match.relationship == .incoming ? .friends : .outgoing
            matches = matches.map { $0.id == match.id ? ContactMatch(
                profile: $0.profile,
                relationship: relationship,
                contactIDs: $0.contactIDs
            ) : $0 }
        } catch {
            message = "That request didn't go through. Try again."
        }
    }

    func setDiscoverable(byEmail: Bool, byPhone: Bool) async {
        guard let matcher = dependencies.contactMatcher else { return }
        do {
            try await matcher.setDiscoverable(byEmail: byEmail, byPhone: byPhone, viewer: dependencies.currentUserID)
            settings = try await matcher.settings(viewer: dependencies.currentUserID)
        } catch {
            message = "Couldn't save that setting."
        }
    }

    var inviteText: String {
        handle.map { "I'm on InIt, where friends work on their goals together. Add me: @\($0)" }
            ?? "I'm on InIt, where friends work on their goals together. Join me!"
    }

    /// The device region's international calling code, for numbers saved without one.
    static var callingCode: String? {
        let codes = [
            "US": "1", "CA": "1", "GB": "44", "IE": "353", "AU": "61", "NZ": "64", "IN": "91", "DE": "49", "FR": "33", "ES": "34",
            "IT": "39", "NL": "31", "SE": "46", "NO": "47", "DK": "45", "FI": "358", "PT": "351", "BR": "55", "MX": "52",
            "JP": "81", "KR": "82", "CN": "86", "SG": "65", "PH": "63", "ZA": "27", "NG": "234", "PK": "92", "BD": "880",
        ]
        return Locale.current.region.flatMap { codes[$0.identifier] }
    }
}

/// Find friends: from contacts, by username, or with an invitation. Contacts are optional, asked
/// for only when the person taps the button, and nobody is ever messaged without them.
@MainActor
struct FindFriendsView: View {
    @State private var viewModel: FindFriendsViewModel
    private let dependencies: AppDependencies
    @Environment(\.colors) private var colors
    #if os(iOS)
        @Environment(\.openURL) private var openURL
    #endif

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        _viewModel = State(initialValue: FindFriendsViewModel(dependencies: dependencies))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if let message = viewModel.message {
                    NoticeBanner(message, kind: .info)
                }
                switch viewModel.stage {
                case .unavailable:
                    EmptyState(
                        systemImage: "person.2",
                        title: "Finding friends needs an InIt account",
                        message: "This build keeps everything on this device, so there's nobody to match yet."
                    )
                case .needsPermission:
                    permission
                case .denied:
                    denied
                case .loading:
                    ProgressView("Checking your contacts").frame(maxWidth: .infinity).padding(Spacing.xl)
                case .noContacts:
                    Text("No contacts to check. You can still invite people or share your profile.")
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                case .results:
                    results
                }
                otherWays
                if let settings = viewModel.settings {
                    discoverability(settings)
                }
            }
            .padding(Spacing.screenMargin)
        }
        .background(colors.background)
        .navigationTitle("Find friends")
        .inlineTitle()
        .task { await viewModel.load() }
        .accessibilityIdentifier("screen.findFriends")
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            MiloSays("Know someone you'd like to grow with?", state: .waving, size: Size.miloRow + Spacing.md)
            Text("InIt checks the contacts you allow against people who chose to be found. Your address book isn't stored or uploaded.")
                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            if viewModel.access == .limited {
                Text("You've shared some of your contacts. You can share more in Settings.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
                    .accessibilityIdentifier("findFriends.limited")
            }
            Button { Task { await viewModel.findFriends() } } label: { Label(
                "Find my friends",
                systemImage: "person.crop.circle.badge.checkmark"
            ) }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .accessibilityIdentifier("findFriends.contacts")
        }
    }

    private var denied: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(viewModel.access == .unavailable ? "Contacts aren't available on this device." : "Contacts access is off for InIt.")
                .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                .accessibilityIdentifier("findFriends.denied")
            Text("That's fine: you can search by username or send an invitation instead.")
                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            #if os(iOS)
                if viewModel.access == .denied, let settings = URL(string: "app-settings:") {
                    Button("Open Settings") { openURL(settings) }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("findFriends.openSettings")
                }
            #endif
        }
    }

    @ViewBuilder private var results: some View {
        section("Already on InIt", viewModel.onInIt, id: "onInIt")
        section("Existing friends", viewModel.existingFriends, id: "friends")
        section("Pending requests", viewModel.pending, id: "pending")
        if viewModel.matches.isEmpty {
            Text("None of your contacts have chosen to be found yet.")
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                .accessibilityIdentifier("findFriends.noMatches")
        }
        if !viewModel.unmatched.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                SectionHeader("Invite your contacts", subtitle: "Sent by you, from your own messages")
                ForEach(viewModel.unmatched.prefix(30)) { contact in
                    HStack {
                        Text(contact.name.isEmpty ? "Unnamed contact" : contact.name).font(Typography.body)
                            .foregroundStyle(colors.textPrimary)
                        Spacer(minLength: 0)
                        ShareLink(item: viewModel.inviteText) { Text("Invite") }
                            .buttonStyle(.inItTertiary)
                            .accessibilityIdentifier("findFriends.invite")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ matches: [ContactMatch], id: String) -> some View {
        if !matches.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                SectionHeader(title)
                ForEach(matches) { match in
                    HStack(spacing: Spacing.md) {
                        FriendAvatar(person: match.profile, presence: nil)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(match.profile.displayName).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Text("@\(match.profile.handle)").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        switch match.relationship {
                        case .none: Button("Add") { Task { await viewModel.add(match) } }.buttonStyle(.inItTertiary)
                        case .incoming: Button("Accept") { Task { await viewModel.add(match) } }.buttonStyle(.inItTertiary)
                        case .outgoing: Chip("Requested")
                        case .friends: Chip("Friends", tone: .success)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("findFriends.\(id).\(match.profile.handle)")
                }
            }
        }
    }

    private var otherWays: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Other ways")
            NavigationLink { FriendsView(dependencies: dependencies) } label: {
                Label("Search by username", systemImage: "magnifyingglass").font(Typography.bodyEmphasis)
            }
            .accessibilityIdentifier("findFriends.username")
            if let handle = viewModel.handle {
                ShareLink(item: viewModel.inviteText) { Label("Share my invitation", systemImage: "square.and.arrow.up") }
                    .font(Typography.bodyEmphasis)
                    .accessibilityIdentifier("findFriends.shareInvite")
                if let code = ProfileCode.image(for: "init:@\(handle)") {
                    HStack(spacing: Spacing.md) {
                        code.resizable().interpolation(.none).frame(width: 96, height: 96)
                            .accessibilityLabel("Your profile code")
                        Text("Friends can scan this with their camera to find @\(handle).")
                            .font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                    .accessibilityIdentifier("findFriends.qr")
                }
            }
        }
    }

    private func discoverability(_ settings: DiscoverySettings) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Who can find you", subtitle: "Off unless you turn it on. Never used for ads or sponsors.")
            Toggle(isOn: Binding(
                get: { settings.byEmail },
                set: { value in Task { await viewModel.setDiscoverable(byEmail: value, byPhone: settings.byPhone) } }
            )) {
                Text(settings.emailVerified ? "By my email address" : "By my email address (needs a Google sign-in for now)")
                    .font(Typography.body)
            }
            .disabled(!settings.emailVerified)
            .tint(colors.accentStrong)
            .accessibilityIdentifier("findFriends.discoverable.email")
            Toggle(isOn: Binding(
                get: { settings.byPhone },
                set: { value in Task { await viewModel.setDiscoverable(byEmail: settings.byEmail, byPhone: value) } }
            )) {
                Text(settings.phoneVerified ? "By my phone number" : "By my phone number (add and verify one first)").font(Typography.body)
            }
            .disabled(!settings.phoneVerified)
            .tint(colors.accentStrong)
            .accessibilityIdentifier("findFriends.discoverable.phone")
        }
    }
}

/// A QR code for a short string, drawn on the device.
enum ProfileCode {
    static func image(for text: String) -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return Image(decorative: cgImage, scale: 1)
    }
}
