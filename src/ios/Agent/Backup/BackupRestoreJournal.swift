import Foundation

private let logger = AppLogger(category: "Backup")

/// Crash-safety marker + persistent staging for a restore in flight
/// (docs/backup-restore-design.md §8.1, review finding B4).
///
/// The rollback snapshot used to live inside the importer's tmp work directory,
/// which a `defer` deletes — so it was guaranteed to be gone or unreachable on
/// the exact failure it existed for. Two consequences: a restore killed
/// mid-flight left the live directories half-overwritten with no recovery path,
/// and nothing on the next launch even knew a restore had been interrupted.
///
/// This moves the snapshot to Application Support (persistent, not purged like
/// tmp) and writes a small marker around the restore so the next launch can
/// reconcile.
enum BackupRestoreJournal {

    private static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        return base.appendingPathComponent("BackupRestore", isDirectory: true)
    }

    private static var markerURL: URL {
        supportDir.appendingPathComponent("in-progress.json")
    }

    /// Snapshot directory for one restore run.
    ///
    /// [review I3] Per-run rather than a fixed path. It used to be a single
    /// shared `rollback/` directory, while `finish()` deletes the whole thing
    /// on a `defer` — so two overlapping restores clobbered each other's
    /// snapshots, and whichever finished first deleted the other's only
    /// recovery state. Overlap is reachable: every call site builds a FRESH
    /// `BackupImporter()` (actor isolation only serialises calls on one
    /// instance), the root-level restore sheet can be opened from any screen,
    /// and the debug RPC path is independent of both. `runId` keeps the paths
    /// disjoint even if the exclusion guard is ever bypassed.
    static func stagingRoot(runId: String) -> URL {
        supportDir.appendingPathComponent("rollback-\(runId)", isDirectory: true)
    }

    /// Every rollback staging directory currently on disk.
    static func allStagingRoots() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: supportDir.path) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: supportDir.path)
        return names.filter { $0.hasPrefix("rollback") }
            .map { supportDir.appendingPathComponent($0, isDirectory: true) }
    }

    struct Marker: Codable {
        var backupId: String
        var startedAt: Date
        var categories: [String]
        var failedCategories: [String] = []
        var completedCategories: [String] = []

        private enum CodingKeys: String, CodingKey {
            case backupId, startedAt, categories, failedCategories, completedCategories
        }

        init(backupId: String, startedAt: Date, categories: [String],
             failedCategories: [String] = [], completedCategories: [String] = []) {
            self.backupId = backupId
            self.startedAt = startedAt
            self.categories = categories
            self.failedCategories = failedCategories
            self.completedCategories = completedCategories
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            backupId = try container.decode(String.self, forKey: .backupId)
            startedAt = try container.decode(Date.self, forKey: .startedAt)
            categories = try container.decode([String].self, forKey: .categories)
            failedCategories = try container.decodeIfPresent([String].self, forKey: .failedCategories) ?? []
            completedCategories = try container.decodeIfPresent([String].self, forKey: .completedCategories) ?? []
        }
    }

    @discardableResult
    static func begin(backupId: String, categories: [String]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: supportDir,
                                                    withIntermediateDirectories: true)
            let marker = Marker(backupId: backupId, startedAt: Date(), categories: categories)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(marker).write(to: markerURL, options: .atomic)
            return true
        } catch {
            logger.error("[Restore] couldn't write in-progress marker; refusing to restore: \(error.localizedDescription)")
            return false
        }
    }

    /// Clear the marker and this run's snapshot after a clean finish.
    ///
    /// Scoped to `runId` so a concurrent restore's staging survives (I3).
    static func finish(runId: String) {
        guard let marker = interrupted(), marker.failedCategories.isEmpty else { return }
        try? FileManager.default.removeItem(at: markerURL)
        try? FileManager.default.removeItem(at: stagingRoot(runId: runId))
    }

    /// A category import may fail after partially modifying a live directory.
    /// Keep its marker and *all* rollback payloads unless rollback succeeded;
    /// the next launch can retry from these persistent snapshots.
    static func finish(runId: String, preservingRecovery: Bool) {
        guard !preservingRecovery else { return }
        finish(runId: runId)
    }

    /// Mark precisely which categories could not be restored in-process.
    /// Other categories may be committed and must not be rolled back on next
    /// launch; this list scopes reconciliation to the failed subset.
    static func markRecoveryNeeded(_ categories: Set<String>) throws {
        guard var marker = interrupted() else { throw CocoaError(.fileReadCorruptFile) }
        marker.failedCategories = Array(Set(marker.failedCategories).union(categories)).sorted()
        try write(marker)
    }

    static func markCategoryCompleted(_ category: String) throws {
        guard var marker = interrupted() else { throw CocoaError(.fileReadCorruptFile) }
        marker.completedCategories = Array(Set(marker.completedCategories).union([category])).sorted()
        marker.failedCategories.removeAll { $0 == category }
        try write(marker)
    }

    private static func write(_ marker: Marker) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(marker).write(to: markerURL, options: .atomic)
    }

    /// A restore that never completed, if any.
    static func interrupted() -> Marker? {
        guard let data = try? Data(contentsOf: markerURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Marker.self, from: data)
    }

    /// Called at launch. Reports an interrupted restore and restores whatever
    /// snapshot survived.
    ///
    /// Deliberately conservative: it puts back the directories it has a
    /// complete copy-aside for and then clears the marker. It does NOT try to
    /// undo the DB-backed categories — those are Merge/LWW and idempotent, so
    /// a half-applied merge is a superset of the previous state rather than a
    /// corruption, and re-running the same restore converges.
    @discardableResult
    static func reconcileAtLaunch() -> Marker? {
        let fm = FileManager.default
        let markerExists = fm.fileExists(atPath: markerURL.path)
        guard let marker = interrupted() else {
            // A present-but-undecodable marker is not evidence of a clean
            // restore. Keep both it and the snapshots for diagnostics/manual
            // recovery rather than sweeping the only rollback data.
            if markerExists {
                logger.error("[Restore] recovery marker is unreadable; preserving rollback snapshots")
                return nil
            }
            // No marker, but staging can still be here: a restore that died
            // before writing the marker, or after clearing it, leaves rollback
            // directories nothing will ever look at again. They hold full
            // copies of the categories being replaced, so for shared files or
            // chats that is the entire directory — silently, for good.
            //
            // Safe to delete precisely BECAUSE there is no marker: the marker
            // is what says a restore is mid-flight and its snapshots are still
            // needed. Without one there is nothing to roll back to.
            let roots: [URL]
            do { roots = try allStagingRoots() }
            catch {
                logger.error("[Restore] couldn't enumerate recovery snapshots; preserving data: \(error.localizedDescription)")
                return nil
            }
            var swept = 0
            for root in roots {
                let bytes = (try? root.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?
                    .totalFileAllocatedSize ?? 0
                try? fm.removeItem(at: root)
                swept += 1
                logger.info("[Restore] swept orphaned rollback staging (\(bytes) bytes)")
            }
            if swept > 0 {
                logger.info("[Restore] swept \(swept) orphaned rollback director(ies)")
            }
            return nil
        }
        logger.error("[Restore] previous restore did NOT complete: backupId=\(marker.backupId) startedAt=\(marker.startedAt) categories=\(marker.categories.joined(separator: ","))")

        let roots: [URL]
        do { roots = try allStagingRoots() }
        catch {
            logger.error("[Restore] couldn't enumerate recovery snapshots; preserving marker: \(error.localizedDescription)")
            return marker
        }
        let complete = reconcileSnapshots(for: marker, stagingRoots: roots)
        if complete {
            try? fm.removeItem(at: markerURL)
        }
        return marker
    }

    /// Reconcile all saved directory/file snapshots. A failed or incomplete
    /// snapshot preserves every stage root, so retry after relaunch remains
    /// possible even if another root was already restored.
    @discardableResult
    static func reconcileSnapshots(for marker: Marker, stagingRoots: [URL]) -> Bool {
        let fm = FileManager.default
        var complete = true
        // Sweep EVERY staging root, not just one: roots are per-run now, and a
        // crash can leave more than one behind.
        let recoveryCategories = marker.failedCategories.isEmpty
            ? Set(marker.categories).subtracting(marker.completedCategories)
            : Set(marker.failedCategories)
        if recoveryCategories.isEmpty {
            for root in stagingRoots { try? fm.removeItem(at: root) }
            return true
        }
        for root in stagingRoots {
            guard fm.fileExists(atPath: root.path) else { continue }
            let names: [String]
            do { names = try fm.contentsOfDirectory(atPath: root.path) }
            catch { complete = false; continue }
            let containsFailedSnapshot = names.contains { filename in
                if filename.hasSuffix(Self.fileSnapshotSidecarSuffix) {
                    let live = root.appendingPathComponent(String(filename.dropLast(Self.fileSnapshotSidecarSuffix.count)))
                    guard let path = try? String(contentsOf: root.appendingPathComponent(filename), encoding: .utf8) else { return false }
                    let leaf = URL(fileURLWithPath: path).lastPathComponent
                    return recoveryCategories.contains("providers") && leaf == "provider-config.json"
                        || recoveryCategories.contains("memory") && leaf == "soul-personalities-v1.json"
                }
                guard let data = try? Data(contentsOf: root.appendingPathComponent(filename, isDirectory: true).appendingPathComponent(".live-path")),
                      let path = String(data: data, encoding: .utf8) else { return false }
                let live = URL(fileURLWithPath: path).lastPathComponent
                return recoveryCategories.contains(where: { category in
                    filename == "\(category)-\(live)"
                })
            }
            if !containsFailedSnapshot {
                // This run's committed snapshots are not part of the failed
                // category set and must not be rolled back.
                try? fm.removeItem(at: root)
                continue
            }
            for name in names {
                let saved = root.appendingPathComponent(name, isDirectory: true)

                // [review I4] File-backed snapshots (providers' single
                // provider-config.json) record their live target in a sidecar,
                // because a plain file has nowhere to put a `.live-path` child.
                // Before this, reconcile skipped them outright — so the
                // crash-recovery path from B4 did not cover the category B3 had
                // just given a rollback to, and the two fixes gave less
                // protection together than either appeared to alone.
                if name.hasSuffix(Self.fileSnapshotSidecarSuffix) {
                    guard let livePath = try? String(contentsOf: saved, encoding: .utf8),
                          !livePath.isEmpty else { complete = false; continue }
                    let liveLeaf = URL(fileURLWithPath: livePath).lastPathComponent
                    let snapshotCategory = liveLeaf == "provider-config.json"
                        ? "providers"
                        : (liveLeaf == SoulPersonalityLibrary.backupName ? "memory" : nil)
                    guard let snapshotCategory, recoveryCategories.contains(snapshotCategory) else { continue }
                    let payload = root.appendingPathComponent(
                        String(name.dropLast(Self.fileSnapshotSidecarSuffix.count)))
                    guard fm.fileExists(atPath: payload.path) else { complete = false; continue }
                    let live = URL(fileURLWithPath: livePath)
                    do { try restoreFileSnapshot(payload: payload, onto: live) }
                    catch { complete = false }
                    continue
                }

                // Snapshot dirs are named "<category>-<lastPathComponent>"; the
                // live target is recorded alongside so reconciliation doesn't
                // have to re-derive it.
                guard let liveData = try? Data(contentsOf: saved.appendingPathComponent(".live-path")),
                      let livePath = String(data: liveData, encoding: .utf8), !livePath.isEmpty
                else {
                    // Directory copies are captured before their category is
                    // allowed to mutate any live file. A directory with no
                    // ownership marker therefore represents an incomplete
                    // pre-write snapshot; discarding that partial copy is safe.
                    let attributes = try? fm.attributesOfItem(atPath: saved.path)
                    guard attributes?[.type] as? FileAttributeType == .typeDirectory else {
                        complete = false
                        continue
                    }
                    do { try fm.removeItem(at: saved) }
                    catch { complete = false }
                    continue
                }
                let live = URL(fileURLWithPath: livePath)
                guard recoveryCategories.contains(where: { name == "\($0)-\(live.lastPathComponent)" }) else {
                    continue
                }
                do { try atomicReplace(directory: saved, onto: live) }
                catch { complete = false }
            }
        }
        if complete {
            var updated = marker
            updated.completedCategories = Array(Set(updated.completedCategories).union(recoveryCategories)).sorted()
            updated.failedCategories.removeAll { recoveryCategories.contains($0) }
            // Commit the journal while every snapshot still exists. If writing
            // fails, the next launch retries from the untouched payloads.
            do { try write(updated) }
            catch {
                logger.error("[Restore] could not update category journal: \(error.localizedDescription)")
                return false
            }
            for root in stagingRoots { try? fm.removeItem(at: root) }
            logger.info("[Restore] launch reconcile completed for backup \(marker.backupId)")
        } else {
            logger.error("[Restore] recovery incomplete; preserving remaining rollback snapshots")
        }
        return complete
    }

    /// Suffix for the sidecar that records a FILE snapshot's live target.
    static let fileSnapshotSidecarSuffix = ".live-path-of"

    /// Restore a file snapshot without consuming its payload. Keeping the
    /// original means recovery can retry if the process dies while restoring a
    /// later file/category in the same run.
    private static func restoreFileSnapshot(payload: URL, onto live: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: live.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staged = live.deletingLastPathComponent()
            .appendingPathComponent(".restore-file-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: payload, to: staged)
        if fm.fileExists(atPath: live.path) {
            _ = try fm.replaceItemAt(live, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: live)
        }
    }

    /// Replace `live` with `saved` without a window where neither exists.
    ///
    /// The previous `removeItem` + `copyItem` pair left the user's directory
    /// deleted and not yet replaced if the process died between the two — for
    /// the shared-files category that is the whole directory. `replaceItemAt`
    /// is the atomic swap this needs.
    static func atomicReplace(directory saved: URL, onto live: URL) throws {
        let fm = FileManager.default
        // replaceItemAt needs the replacement to sit next to the target, and it
        // consumes it, so work from a copy.
        let staged = live.deletingLastPathComponent()
            .appendingPathComponent(".restore-swap-\(UUID().uuidString)", isDirectory: true)
        try? fm.removeItem(at: staged)
        try fm.copyItem(at: saved, to: staged)
        // Don't carry the bookkeeping file into the live tree.
        try? fm.removeItem(at: staged.appendingPathComponent(".live-path"))
        if fm.fileExists(atPath: live.path) {
            _ = try fm.replaceItemAt(live, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: live)
        }
    }
}
