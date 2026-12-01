//
//  DocumentPicker.swift
//  MinisApp
//
//  [T-trollstore-file-import] A UIDocumentPickerViewController wrapper with
//  `asCopy: true`. SwiftUI's `.fileImporter` always opens the picker with
//  `asCopy: false`, which hands back a security-scoped URL that must be
//  resolved through a bookmark — and bookmark resolution fails on this
//  device's platform-signed build with `Cocoa 257 / Could not resolve
//  bookmark`, so the importer's callback never receives a usable URL and
//  attachments silently vanish. `asCopy: true` makes the system copy the
//  chosen file into the app's own temporary directory first and hand back a
//  plain, directly-readable file URL — the same thing Flutter's file_picker
//  does, and why DSH Go (also a TrollStore install) can attach files while
//  Minis cannot.
//
//  Usage: present this controller from the same place `.fileImporter` was
//  used, and forward every returned URL to the view model.
//
//  Presentation: this is a UIKit controller, so it is shown through a small
//  representable that presents it on the view controller already on screen.
//  Wrapping the picker itself in a `.sheet` does not compile: in copy mode
//  the initialiser is `init(forOpeningContentTypes:asCopy:)`, which takes a
//  Bool — not the `shouldShowFileExtensions`-style parameter list.
//

import SwiftUI
import UniformTypeIdentifiers

/// Presents the system document picker in copy mode.
struct DocumentPickerView: UIViewControllerRepresentable {
    /// Content types to offer. Matches the old `.fileImporter` list.
    var contentTypes: [UTType] = [
        .image, .pdf, .plainText, .json, .sourceCode,
        .presentation, .spreadsheet, .data, .movie, .audio,
    ]
    var allowsMultipleSelection = false
    /// Called with the picked copies (already inside the app's temp dir).
    var onPick: ([URL]) -> Void
    /// Called when the user cancels, so the caller can reset its flag.
    var onCancel: () -> Void = {}

    func makeUIViewController(context: Context) -> UIViewController {
        // A zero-size host controller; the picker is presented on top of it.
        let host = UIViewController()
        host.view.isUserInteractionEnabled = false
        return host
    }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        guard !context.coordinator.presented else { return }
        // Wait until the host is in a window; presenting from a detached
        // controller is a no-op.
        DispatchQueue.main.async {
            guard host.view.window != nil, !context.coordinator.presented else { return }
            context.coordinator.presented = true

            let picker = UIDocumentPickerViewController(
                forOpeningContentTypes: contentTypes,
                asCopy: true)
            picker.allowsMultipleSelection = allowsMultipleSelection
            picker.shouldShowFileExtensions = true
            picker.delegate = context.coordinator

            // Present from whatever is already on screen so the picker is
            // not covered by a dismissal animation.
            var top: UIViewController = host
            while let presented = top.presentedViewController { top = presented }
            top.present(picker, animated: true)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void
        private let onCancel: () -> Void
        var presented = false

        init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}
