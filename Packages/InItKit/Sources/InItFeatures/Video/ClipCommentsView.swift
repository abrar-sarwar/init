import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
struct ClipCommentsView: View {
    let post: VideoPost
    let viewModel: ClipsFeedViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @State private var comments: [VideoComment] = []
    @State private var text = ""
    @State private var feedback: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.md) {
                        if comments.isEmpty {
                            Text("No comments yet").font(Typography.body).foregroundStyle(colors.textSecondary)
                        }
                        ForEach(comments) { comment in
                            Card(padding: Spacing.md) {
                                HStack(alignment: .top, spacing: Spacing.sm) {
                                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                                        Text(viewModel.authors[comment.authorID]?.displayName ?? "Member").font(Typography.label)
                                        Text(comment.text).font(Typography.body)
                                    }
                                    Spacer()
                                    if comment.authorID != viewModel.me {
                                        Menu("Comment options", systemImage: "ellipsis") {
                                            Button("Report and hide", role: .destructive) { Task { await report(comment) } }
                                        }
                                        .labelStyle(.iconOnly)
                                    }
                                }
                            }
                        }
                    }
                    .padding(Spacing.screenMargin)
                }
                if let feedback {
                    Text(feedback).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                HStack(spacing: Spacing.sm) {
                    InItTextField("Add a comment", text: $text, systemImage: "bubble")
                    Button { Task { await send() } } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(RoundIconButtonStyle(.primary))
                        .accessibilityLabel("Post comment")
                        .disabled(working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 300)
                }
                .padding(Spacing.screenMargin)
            }
            .navigationTitle("Comments")
            .inlineTitle()
            .toolbar { Button("Done") { dismiss() } }
            .task { await load() }
        }
    }

    private func load() async {
        do { comments = try await viewModel.comments(on: post) } catch { feedback = "Couldn't load the comments." }
    }

    private func send() async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            try await viewModel.addComment(text, to: post)
            text = ""
            feedback = nil
            await load()
        } catch {
            feedback = "Couldn't post your comment."
        }
    }

    private func report(_ comment: VideoComment) async {
        do {
            try await viewModel.reportComment(comment)
            await load()
        } catch {
            feedback = "Couldn't report this comment."
        }
    }
}
