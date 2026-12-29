import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// System file picker. Files arrive as private copies, so no security scope is needed.
struct DocumentPicker: UIViewControllerRepresentable {
    let request: PickerRequest

    func makeCoordinator() -> Coordinator { Coordinator(request) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: request.zip ? [.zip, .data] : [.data], asCopy: true)
        picker.allowsMultipleSelection = request.multiple
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    /// Covers dismissal by swipe, which does not always report a cancellation.
    static func dismantleUIViewController(_ picker: UIDocumentPickerViewController, coordinator: Coordinator) {
        DispatchQueue.main.async { coordinator.finish([]) }
    }

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let request: PickerRequest
        private var finished = false

        init(_ request: PickerRequest) { self.request = request }

        func finish(_ urls: [URL]) {
            guard !finished else { return }
            finished = true
            request.picked(urls)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish([]) }
    }
}
