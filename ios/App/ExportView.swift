import SwiftUI
import UIKit

/// Share sheet for a finished download: Save to Files, AirDrop and other apps.
struct ExportView: UIViewControllerRepresentable {
    let file: ExportedFile
    let finished: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            // Cancelling one destination returns to the sheet with an activity set.
            if completed || activity == nil { finished(completed) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
