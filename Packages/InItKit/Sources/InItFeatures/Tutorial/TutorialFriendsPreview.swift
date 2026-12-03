import InItDesignSystem
import SwiftUI

/// What the Friends screen looks like, shown during the tour. It is a picture, not the live screen:
/// the people in it are illustrated examples and are labelled that way, so the tour never suggests
/// anyone has been found or invited. Nothing here can be tapped or saved.
struct TutorialFriendsPreview: View {
    @Environment(\.colors) private var colors
    @State private var query = ""

    private static let examples: [(name: String, handle: String, line: String)] = [
        ("Maya", "maya.runs", "Running most mornings"),
        ("Jordan", "jordan.reads", "20 pages a day"),
        ("Sam", "sam.sketches", "Sketching every evening"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                InItTextField("Search by username", text: $query, systemImage: "magnifyingglass")
                    .plainTextField()
                    .tutorialTarget(.friendSearch)
                Label("Find friends from contacts or an invite", systemImage: "person.crop.circle.badge.plus")
                    .font(Typography.bodyEmphasis)
                    .foregroundStyle(colors.accentStrong)
                Label("Start a challenge with friends", systemImage: "flag.2.crossed")
                    .font(Typography.bodyEmphasis)
                    .foregroundStyle(colors.accentStrong)
                SectionHeader("Friends look like this")
                VStack(spacing: 0) {
                    ForEach(Array(Self.examples.enumerated()), id: \.offset) { index, friend in
                        HStack(spacing: Spacing.md) {
                            Avatar(initials: String(friend.name.prefix(1)), size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(friend.name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                                Text("@\(friend.handle) · \(friend.line)").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Text("Add")
                                .font(Typography.footnote.weight(.semibold))
                                .padding(.horizontal, Spacing.md).padding(.vertical, 6)
                                .background(Capsule().fill(colors.accentSoft))
                                .foregroundStyle(colors.accentStrong)
                        }
                        .padding(.vertical, Spacing.sm)
                        if index < Self.examples.count - 1 {
                            Divider()
                        }
                    }
                }
                Text("These are examples, not real people. Friends you add show up here, and only people you choose are ever told.")
                    .font(Typography.caption)
                    .foregroundStyle(colors.textTertiary)
            }
            .padding(Spacing.screenMargin)
        }
        .background(colors.background)
        .navigationTitle("Friends")
        .inlineTitle()
        .accessibilityIdentifier("screen.friends.preview")
    }
}
