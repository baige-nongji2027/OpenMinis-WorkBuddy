//
//  DocumentPicker.swift
//  MinisApp
//
//  [T-trollstore-file-import] The system document picker, opened in COPY mode.
//
//  SwiftUI's `.fileImporter` always opens `UIDocumentPickerViewController`
//  with `asCopy: false`, which hands back a security-scoped URL that must be
//  resolved through a bookmark — and bookmark resolution fails on this
//  device's platform-signed build (`Cocoa 257 / Could not resolve bookmark`),
//  so the importer's callback never received a usable URL and attachments
//  silently vanished. `asCopy: true` makes the system copy the chosen file
//  into the app's own temporary directory first and hand back a plain,
//  directly-readable file URL — the same thing Flutter's file_picker does
//  (whose iOS handler this mirrors), and why DSH Go, also a TrollStore
//  install, could attach files while Minis could not.
//
//  Presentation: the picker is a UIKit controller, so it is presented on the
//  app's own top view controller rather than from inside a SwiftUI sheet. A
//  sheet that only existed to hold the picker animated in first and was
//  pushed aside immediately after, which read as entering the picker twice.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Presents the system document picker in copy mode, on the app's own
/// controller. One `present(_:…)` call per tap; the picker dismisses itself.
enum DocumentPickerView {
    /// Content types to offer. Matches the old `.fileImporter` list.
    static let defaultContentTypes: [UTType] = [
        .image, .pdf, .plainText, .json, .sourceCode,
        .presentation, .spreadsheet, .data, .movie, .audio,
    ]

    /// The delegate stays alive for as long as its picker is on screen.
    private static var retained: [PickerDelegate] = [] {
        didSet {
            retained.removeAll { $0.finished }
        }
    }

    /// Shows the picker. `onPick` receives the picked copies, which are
    /// already inside the app's temporary directory.
    static func present(
        types: [UTType] = defaultContentTypes,
        allowsMultipleSelection: Bool = false,
        onPick: @escaping ([URL]) -> Void,
        onCancel: @escaping () -> Void = {}
    ) {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: types,
            asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true

        let delegate = PickerDelegate(onPick: onPick, onCancel: onCancel)
        picker.delegate = delegate
        retained.append(delegate)

        topViewController()?.present(picker, animated: true)
    }

    /// The frontmost view controller: the one a sheet or an alert would be
    /// shown from, wherever the app currently is.
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
        let window = scene?.keyWindow ?? scene?.windows.first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            // An alert or another modal is on top; present above it.
            if presented is UIAlertController { break }
            top = presented
        }
        return top
    }

    private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void
        private let onCancel: () -> Void
        /// Set once the picker answered, so the registry can drop it.
        private(set) var finished = false

        init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finished = true
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finished = true
            onCancel()
        }
    }
}
