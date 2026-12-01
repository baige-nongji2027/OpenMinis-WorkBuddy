import Foundation
import UIKit
import UniformTypeIdentifiers

/// Processes NSExtensionItems from the share sheet and stages them where the
/// main app can pick them up.
///
/// [T-share-no-app-group] Files are staged through `ShareTransfer` — into the
/// host app's own data container — because the App Group container this used
/// to rely on does not exist for a TrollStore install (neither this app nor
/// the one it was compared with holds the entitlement), so every copy failed
/// silently and a share sat on its loading screen.
///
/// Main-actor bound: the view controller reads its state when the time limit
/// cuts processing short, while a provider load may still be suspended.
@MainActor
final class ShareViewModel {
    private var pendingItems: [PendingShare.Item] = []
    private let inlineTextLimit = 1000
    /// [T-share-one-link] What the providers returned, before the rules in
    /// `ShareItemRules.reduce` decide what one share keeps.
    private var candidates: [ShareItemRules.Candidate] = []
    private var currentGroup = 0
    /// Local copies of shared files, moved to the host app when saving.
    private var stagedFiles: [URL] = []
    /// Staging directory inside the extension's own container; emptied when
    /// the share is staged for the host app.
    private var scratchDirectory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("share-scratch", isDirectory: true)

    /// How many items this share produced (after `processExtensionItems`).
    var itemCount: Int { pendingItems.count }

    /// Process all extension items from the share context.
    func processExtensionItems(_ extensionItems: [NSExtensionItem]) async {
        pendingItems.removeAll()
        candidates.removeAll()
        stagedFiles.removeAll()
        try? FileManager.default.removeItem(at: scratchDirectory)
        try? FileManager.default.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)

        for (group, extensionItem) in extensionItems.enumerated() {
            guard let attachments = extensionItem.attachments else { continue }
            currentGroup = group

            for provider in attachments {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    await processURL(provider)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    await processText(provider)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    await processImage(provider)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    await processVideo(provider)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.item.identifier) {
                    await processFile(provider)
                }
            }
        }
        finalizeItems()
    }

    /// [T-share-one-link] Apply the rules, then turn what is left into items.
    /// Also called when processing is cut short by the extension's time limit,
    /// so whatever was loaded by then is still delivered.
    func finalizeItems() {
        let kept = ShareItemRules.reduce(candidates)
        if kept.count != candidates.count {
            NSLog("[ShareExt] rules kept %d of %d loaded values", kept.count, candidates.count)
        }
        pendingItems = kept.compactMap { candidate in
            switch candidate.source {
            case .attachment:
                return .init(kind: .attachment, value: candidate.value)
            case .webURL:
                return .init(kind: .inlineText, value: candidate.value)
            case .text:
                guard candidate.value.count > inlineTextLimit else {
                    return .init(kind: .inlineText, value: candidate.value)
                }
                let fileName = "shared-text-\(UUID().uuidString.prefix(8)).txt"
                let dest = scratchDirectory.appendingPathComponent(fileName)
                guard (try? candidate.value.write(to: dest, atomically: true, encoding: .utf8)) != nil else {
                    return nil
                }
                stagedFiles.append(dest)
                return .init(kind: .attachment, value: fileName)
            }
        }
    }

    private func add(_ source: ShareItemRules.Candidate.Source, _ value: String) {
        candidates.append(.init(source: source, value: value, group: currentGroup))
    }

    /// Hands what was shared to the main app and returns true when it got
    /// there. Inline text and the staged files go through `ShareTransfer`,
    /// which writes into the host app's own container.
    func save() -> Bool {
        guard !pendingItems.isEmpty else { return false }

        let text = pendingItems
            .filter { $0.kind == .inlineText }
            .map(\.value)
            .joined(separator: "\n")
        // `pendingItems` keeps the staged file names; map them back to the
        // copies in the scratch directory.
        let attachmentFiles: [URL] = pendingItems
            .filter { $0.kind == .attachment }
            .compactMap { item in
                stagedFiles.first { $0.lastPathComponent == item.value }
            }

        let ok = ShareTransfer.stage(text: text.isEmpty ? nil : text, files: attachmentFiles)
        NSLog("[ShareExt] staged %d files + text=%d into host container: %@",
              attachmentFiles.count, text.isEmpty ? 0 : 1, ok ? "true" : "false")
        try? FileManager.default.removeItem(at: scratchDirectory)
        return ok
    }

    // MARK: - Processors

    private func processURL(_ provider: NSItemProvider) async {
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier),
              let url = item as? URL else { return }

        // file:// URLs are local files — treat as file attachment, not inline text
        if url.isFileURL {
            copyFile(from: url)
            return
        }

        add(.webURL, url.absoluteString)
    }

    /// Copy a local file into the extension's scratch directory, as an
    /// attachment. Images are re-encoded as JPEG so the host app gets a type
    /// every model accepts.
    private func copyFile(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "gif", "webp", "heic"].contains(ext),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data),
           let jpegData = image.jpegData(compressionQuality: 0.85) {
            store(data: jpegData, as: "shared-image-\(UUID().uuidString.prefix(8)).jpg")
            return
        }

        store(file: url, as: "shared-\(UUID().uuidString.prefix(8))_\(url.lastPathComponent)")
    }

    private func store(data: Data, as name: String) {
        let dest = scratchDirectory.appendingPathComponent(name)
        do {
            try data.write(to: dest)
            stagedFiles.append(dest)
            add(.attachment, name)
        } catch {
            NSLog("[ShareExt] store failed for %@: %@", name, error.localizedDescription)
        }
    }

    private func store(file url: URL, as name: String) {
        let dest = scratchDirectory.appendingPathComponent(name)
        do {
            var coordErr: NSError?
            var copyErr: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordErr) { readURL in
                do { try FileManager.default.copyItem(at: readURL, to: dest) } catch { copyErr = error }
            }
            if let coordErr { throw coordErr }
            if let copyErr { throw copyErr }
            stagedFiles.append(dest)
            add(.attachment, name)
        } catch {
            NSLog("[ShareExt] copy failed for %@: %@", url.lastPathComponent, error.localizedDescription)
        }
    }

    private func processText(_ provider: NSItemProvider) async {
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier),
              let text = item as? String else { return }

        // Long text becomes a file in `finalizeItems`, after the rules ran.
        add(.text, text)
    }

    private func processImage(_ provider: NSItemProvider) async {
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) else { return }
        var image: UIImage?
        if let uiImage = item as? UIImage {
            image = uiImage
        } else if let imageData = item as? Data {
            image = UIImage(data: imageData)
        } else if let url = item as? URL, let data = try? Data(contentsOf: url) {
            image = UIImage(data: data)
        }

        if let image, let jpegData = image.jpegData(compressionQuality: 0.85) {
            store(data: jpegData, as: "shared-image-\(UUID().uuidString.prefix(8)).jpg")
        }
    }

    private func processVideo(_ provider: NSItemProvider) async {
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.movie.identifier),
              let url = item as? URL else { return }

        let ext = url.pathExtension.lowercased()
        let suffix = ext.isEmpty ? "mov" : ext
        store(file: url, as: "shared-video-\(UUID().uuidString.prefix(8)).\(suffix)")
    }

    private func processFile(_ provider: NSItemProvider) async {
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.item.identifier),
              let url = item as? URL else { return }

        store(file: url, as: "shared-\(UUID().uuidString.prefix(8))_\(url.lastPathComponent)")
    }
}
