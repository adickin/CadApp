import SwiftUI
import UIKit

/// Thin wrapper for exporting a file via the system share sheet.
/// Files.app integration (UIDocumentBrowserViewController) is Phase 6 --
/// this is Phase 1's export path (ROADMAP.md Phase 1, item 7).
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
