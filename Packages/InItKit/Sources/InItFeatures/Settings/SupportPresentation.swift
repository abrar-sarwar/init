import InItDesignSystem
import SwiftUI
#if canImport(SafariServices)
    import SafariServices
#endif
#if canImport(MessageUI)
    import MessageUI
#endif

/// What Settings › Support is showing: the help page, or the problem report in Mail.
enum SupportSheet: Identifiable {
    case help(URL)
    case report(address: String, report: ProblemReport)

    var id: String {
        switch self {
        case let .help(url): "help-\(url.absoluteString)"
        case let .report(address, _): "report-\(address)"
        }
    }
}

extension View {
    /// Presents the help page in the app, and the problem report in Mail's composer.
    func supportSheet(_ sheet: Binding<SupportSheet?>) -> some View {
        self.sheet(item: sheet) { item in
            switch item {
            case let .help(url):
                SupportHelpView(url: url).ignoresSafeArea()
            case let .report(address, report):
                SupportMailView(address: address, report: report).ignoresSafeArea()
            }
        }
    }
}

enum SupportMail {
    /// Whether Mail can compose here; otherwise the report goes through a `mailto:` link.
    @MainActor
    static var canCompose: Bool {
        #if canImport(MessageUI) && os(iOS)
            MFMailComposeViewController.canSendMail()
        #else
            false
        #endif
    }
}

#if canImport(SafariServices) && os(iOS)
    struct SupportHelpView: UIViewControllerRepresentable {
        let url: URL

        func makeUIViewController(context _: Context) -> SFSafariViewController {
            SFSafariViewController(url: url)
        }

        func updateUIViewController(_: SFSafariViewController, context _: Context) {}
    }
#else
    struct SupportHelpView: View {
        let url: URL
        var body: some View {
            Link("Open help", destination: url)
        }
    }
#endif

#if canImport(MessageUI) && os(iOS)
    struct SupportMailView: UIViewControllerRepresentable {
        let address: String
        let report: ProblemReport
        @Environment(\.dismiss) private var dismiss

        func makeCoordinator() -> Coordinator {
            Coordinator(dismiss: dismiss)
        }

        func makeUIViewController(context: Context) -> MFMailComposeViewController {
            let composer = MFMailComposeViewController()
            composer.mailComposeDelegate = context.coordinator
            composer.setToRecipients([address])
            composer.setSubject(ProblemReport.subject)
            composer.setMessageBody(report.body, isHTML: false)
            return composer
        }

        func updateUIViewController(_: MFMailComposeViewController, context _: Context) {}

        final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
            let dismiss: DismissAction
            init(dismiss: DismissAction) {
                self.dismiss = dismiss
            }

            func mailComposeController(
                _: MFMailComposeViewController,
                didFinishWith _: MFMailComposeResult,
                error _: (any Error)?
            ) {
                // Mail calls its delegate on the main thread.
                let dismiss = dismiss
                MainActor.assumeIsolated { dismiss() }
            }
        }
    }
#else
    struct SupportMailView: View {
        let address: String
        let report: ProblemReport
        var body: some View {
            if let url = report.mailtoURL(to: address) {
                Link("Write the report", destination: url)
            }
        }
    }
#endif
