import Foundation

/// The Share Extension's transfer channel to the main app.
///
/// [T-share-no-app-group] Neither this app nor the app it was compared with
/// (DSH Go) actually holds an App Group entitlement once signed for
/// TrollStore: both main binaries and both extensions carry only
/// `com.apple.private.security.container-required`. So
/// `containerURL(forSecurityApplicationGroupIdentifier:)` returns nil and the
/// old App Group channel could never move a file — a share from the Files app
/// just sat on its loading screen.
///
/// The extension instead writes into a drop folder inside the *host app's*
/// data container, which the extension can derive from its own bundle: its
/// bundle ID is `<host>.ShareExtension`, and a sandboxed app's container is
/// `/private/var/mobile/Containers/Data/Application/<uuid>` symlinked from
/// `HOME` — the same trick `file://` URLs and "Open in" use.
///
/// The main app reads the same folder through its own `Documents`.
enum ShareTransfer {
    /// Folder name, relative to the host app's Documents, holding staged
    /// shares. The main app deletes what it consumed.
    static let folderName = "SharedInbox"
    /// Manifest written next to the staged files, read by the main app.
    static let manifestName = "pending.json"

    private static let containerRoot = "/private/var/mobile/Containers/Data/Application"

    // MARK: - Host app container

    /// The bundle ID of the app that hosts this extension, e.g.
    /// `io.github.ccch1mneyyy.dshgo` for `…dshgo.ShareExtension`.
    static var hostBundleID: String? {
        let own = Bundle.main.bundleIdentifier ?? ""
        guard let range = own.range(of: ".", options: .backwards) else { return nil }
        return String(own[own.startIndex..<range.lowerBound])
    }

    /// The host app's data container: the sibling data container whose
    /// `.com.apple.mobile_container_manager.metadata.plist` names the host
    /// bundle ID.
    static func hostDataContainer() -> URL? {
        guard let host = hostBundleID else { return nil }
        let fm = FileManager.default
        guard let uuids = try? fm.contentsOfDirectory(atPath: containerRoot) else { return nil }
        for uuid in uuids {
            let container = URL(fileURLWithPath: containerRoot).appendingPathComponent(uuid)
            let meta = container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let data = try? Data(contentsOf: meta),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { continue }
            let id = plist["MCMMetadataIdentifier"] as? String
            if id == host {
                return container
            }
        }
        return nil
    }

    // MARK: - Paths

    /// Where the extension stages a shared file: the host app's Documents.
    static func inboxDirectory() -> URL? {
        guard let container = hostDataContainer() else { return nil }
        return container
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// What the extension leaves for the main app to pick up.
    struct Manifest: Codable {
        /// File names inside the inbox directory, in share order.
        var files: [String]
        /// Inline text the share carried, if any.
        var text: String?
    }

    // MARK: - Extension side

    /// Stages `data` (or a copy of `source`) into the inbox and writes the
    /// manifest. Returns false when the host container could not be found or
    /// written — the caller then reports the share as failed instead of
    /// pretending it worked.
    @discardableResult
    static func stage(text: String?, files: [URL]) -> Bool {
        guard let inbox = inboxDirectory() else { return false }
        let fm = FileManager.default
        do {
            // Start clean: an unconsumed earlier share would otherwise be
            // delivered along with this one.
            if fm.fileExists(atPath: inbox.path) {
                try fm.removeItem(at: inbox)
            }
            try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        } catch {
            return false
        }

        var staged: [String] = []
        for source in files {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            let name = "share-\(UUID().uuidString.prefix(8))-\(source.lastPathComponent)"
            let dest = inbox.appendingPathComponent(name)
            do {
                var coordErr: NSError?
                var copyErr: Error?
                NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordErr) { readURL in
                    do { try fm.copyItem(at: readURL, to: dest) } catch { copyErr = error }
                }
                if let coordErr { throw coordErr }
                if let copyErr { throw copyErr }
                staged.append(name)
            } catch {
                NSLog("[ShareExt] stage failed for %@: %@", source.lastPathComponent, error.localizedDescription)
            }
        }

        guard !staged.isEmpty || (text?.isEmpty == false) else { return false }

        let manifest = Manifest(files: staged, text: text)
        guard let data = try? JSONEncoder().encode(manifest) else { return false }
        return (try? data.write(to: inbox.appendingPathComponent(manifestName), options: .atomic)) != nil
    }

    // MARK: - Main app side

    /// Directory the main app reads staged shares from (its own Documents).
    static func inboxForHost() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// Reads and removes the staged share, returning its manifest and the
    /// staged file URLs.
    static func consume() -> (Manifest, [URL])? {
        guard let inbox = inboxForHost() else { return nil }
        let manifestURL = inbox.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        else { return nil }
        let urls = manifest.files.map { inbox.appendingPathComponent($0) }.filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
        try? FileManager.default.removeItem(at: manifestURL)
        return (manifest, urls)
    }

    /// Removes the staged files after the main app copied them.
    static func cleanInbox() {
        guard let inbox = inboxForHost() else { return }
        try? FileManager.default.removeItem(at: inbox)
    }
}
