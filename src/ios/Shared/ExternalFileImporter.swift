import Foundation

private let importLog = AppLogger(category: "Share")

/// Ingests a `file://` URL that arrived via "Open in Minis" / "Copy to Minis"
/// from the Files app (or any document provider) into the SAME PendingShare
/// pipeline the Share Extension uses. The file is copied into the App Group
/// shared transfer directory and surfaced as a `.attachment` item, so it flows
/// through AIChatView.injectPendingShareIfNeeded — which already detects a
/// Provider-export JSON and prompts import-vs-attach (#678). No separate
/// detection path. [T-ios-json-open-provider-import-prompt]
enum ExternalFileImporter {

    /// True if `url` is a local file we should ingest (vs a `minis://` deep link).
    static func canIngest(_ url: URL) -> Bool {
        url.isFileURL
    }

    /// Copy the incoming file into the shared transfer dir and raise a pending
    /// share so the normal consume → detect → prompt flow runs. The file was
    /// staged when the completion receives `true`.
    ///
    /// Files-app URLs are typically security-scoped, so the read is bracketed
    /// with start/stopAccessingSecurityScopedResource and copied into our
    /// sandbox before the scope is released.
    ///
    /// [T-share-ingest-off-main] The whole body used to run synchronously on
    /// whatever thread called it, and every caller is the main actor: SwiftUI's
    /// `.onOpenURL`, `AppDelegate.scene(_:openURLContexts:)`, and the
    /// unlock-replay path. Two of the steps block for as long as they take —
    /// `NSFileCoordinator.coordinate(readingItemAt:)` performs a synchronous
    /// XPC round-trip to the owning document provider (so an iCloud placeholder
    /// or an unresponsive provider stalls the caller), and `copyItem` copies
    /// the whole file. Sharing a few multi-megabyte files from Files/Filza into
    /// Minis therefore froze the app on the main thread before anything was
    /// even handed over, which the scene-update watchdog punishes with a kill
    /// once it passes 10 s. The work is now done on a background queue and only
    /// the handoff comes back to the main actor.
    ///
    /// - Returns: true when the URL was accepted for staging (the copy itself
    ///   reports its outcome through `completion`).
    @discardableResult
    static func ingest(_ url: URL,
                       into coordinator: ShareCoordinator,
                       completion: (@MainActor (Bool) -> Void)? = nil) -> Bool {
        guard url.isFileURL else {
            return false
        }
        guard let dir = SharedContainerStore.sharedFileDirectory else {
            importLog.error("[Share] ingest: sharedFileDirectory is nil — cannot stage \(url.lastPathComponent)")
            return false
        }

        // Use a unique on-disk name to avoid colliding with a concurrent share,
        // but keep the original extension so downstream type checks (e.g. the
        // .json gate in providerExportJSON) still work.
        let ext = url.pathExtension
        let stagedName = "open-\(UUID().uuidString)" + (ext.isEmpty ? "" : ".\(ext)")
        let sourceName = url.lastPathComponent
        importLog.info("[Share] ingest: staging \(sourceName) as \(stagedName) on a background queue")

        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(stagedName)
            do {
                // NSFileCoordinator gives the document provider a chance to
                // materialize a not-yet-downloaded iCloud file before we copy.
                var coordErr: NSError?
                var copyErr: Error?
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordErr) { readURL in
                    do {
                        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                        try fm.copyItem(at: readURL, to: dest)
                    } catch { copyErr = error }
                }
                if let coordErr { throw coordErr }
                if let copyErr { throw copyErr }
            } catch {
                importLog.error("[Share] ingest: failed to copy \(sourceName): \(error.localizedDescription)")
                Task { @MainActor in completion?(false) }
                return
            }

            let share = PendingShare(
                items: [PendingShare.Item(kind: .attachment, value: stagedName)],
                timestamp: Date()
            )
            SharedContainerStore.savePendingShare(share)
            importLog.info("[Share] ingest: staged \(sourceName) as \(stagedName) and raising pending share")
            Task { @MainActor in
                coordinator.raisePendingShare()
                completion?(true)
            }
        }
        return true
    }
}
