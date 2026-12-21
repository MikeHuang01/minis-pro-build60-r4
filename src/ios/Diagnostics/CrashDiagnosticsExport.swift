import Foundation

/// [T-crash-diag-export] Builds the crash-diagnostics bundle a user / tester
/// sends after an unexpected exit: breadcrumbs of earlier runs, the minimal
/// signal contexts, MetricKit JSON, the current run's breadcrumbs (fixed page
/// and resource slots included), the reports CrashReporter wrote after the
/// earlier exits ([T-crash-diag-export-crashlogs], see `CrashLog`) and the last
/// ~2 MB of the log - all passed through LogRedaction before they are written.
///
/// Foundation only (no UIKit, no app singletons): the caller hands in the
/// sources, so MinisTests/Standalone/CrashDiagnosticsExportTests.swift can run
/// it as shipped.
enum CrashDiagnosticsExport {
    /// How much of the newest log goes into the bundle.
    static let logTailBytes = 2 * 1024 * 1024

    enum Kind: String {
        case breadcrumbs, context, metricKit = "metrickit", log, readme
        /// Sanitising for each kind: logs also lose request bodies.
        func sanitize(_ text: String) -> String {
            self == .log ? LogRedaction.sanitizeLogForExport(text) : LogRedaction.sanitizeForExport(text)
        }
    }

    /// One file of the bundle: where it goes and how to get its text.
    struct Source {
        let kind: Kind
        /// Path inside the bundle, e.g. "breadcrumbs/run-1790866208036.txt".
        let path: String
        let text: () -> String?
    }

    /// Writes every source (sanitised) under `root`, plus a manifest README.
    /// Returns the relative paths written.
    @discardableResult
    static func writeBundle(_ sources: [Source], into root: URL, header: String) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var written: [String] = []
        for source in sources {
            guard let raw = source.text(), !raw.isEmpty else { continue }
            let url = root.appendingPathComponent(source.path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(source.kind.sanitize(raw).utf8).write(to: url, options: .atomic)
            written.append(source.path)
        }
        let readme = header + "\n\nFiles:\n" + written.map { "  \($0)" }.joined(separator: "\n")
            + "\n\nRedacted before export: API keys (sk-...), Bearer tokens, Authorization values, "
            + "URL query parameters, e-mail addresses; request bodies in logs are reduced to their size.\n"
        try Data(readme.utf8).write(to: root.appendingPathComponent("README.txt"), options: .atomic)
        return written + ["README.txt"]
    }

    /// The last `maxBytes` of a text file, starting at a line boundary.
    static func tail(of url: URL, maxBytes: Int = logTailBytes) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return nil }
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let nl = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: nl)...])
        }
        return text
    }

    /// Crash reports are written next to the running logs, but their names
    /// (`crash-yyyyMMdd-HHmmss.log`) are deliberately not running logs. The
    /// export used to collect only the running log, so the files the crash
    /// reporter had already written were missing from the diagnostics bundle.
    /// Collect every crash report (bounded by the reporter's own retention)
    /// as a sanitised log-kind source under `crash-logs/`.
    static func crashLogSources(in directory: URL) -> [Source] {
        CrashLog.reports(in: directory).map { url in
            Source(kind: .log, path: "crash-logs/\(url.lastPathComponent)") {
                tail(of: url, maxBytes: CrashLog.tailBytes)
            }
        }
    }

    /// Zips `folder` into `destination` with the system's own archiver
    /// (NSFileCoordinator .forUploading) - no third-party code.
    static func zip(folder: URL, to destination: URL) throws {
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinatorError) { zipped in
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: zipped, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }
    }

    // MARK: - Crash reports on disk [T-crash-diag-export-crashlogs]

    /// The reports `CrashReporter.writeReport` leaves in its Logs directory
    /// (`crash-yyyyMMdd-HHmmss.log`), which the export bundle used to miss
    /// completely.
    ///
    /// Device evidence (R15 freeze, 2026-12-21): the app logged
    /// "Crash report written: crash-20261221-205535.log" and
    /// "… crash-20261221-205556.log", yet the exported
    /// Minis-crash-diagnostics-*.zip held only breadcrumbs, contexts, MetricKit
    /// and the running log - the two files that actually carry the stack were
    /// not in it, so the crash could not be read at all. The export now lists
    /// what is on disk instead of assuming, and only what is on disk: no
    /// guessed names, no path that is not the reporter's own directory.
    ///
    /// What counts as a report is CrashReporter's own rule (and
    /// LoggingManager.logFiles()'s `type == "crash"`): a `crash-…` name with a
    /// `.log` extension. Anything else in that shared directory (minis-*.log,
    /// metrickit-*.json, other apps' leftovers) is not a crash report and is
    /// not collected here.
    enum CrashLog {
        /// Prefix + extension CrashReporter.writeReport uses.
        static let namePrefix = "crash-"
        static let nameSuffix = ".log"

        /// How many reports go in, newest first. Same depth as the crash
        /// contexts the app already keeps (CrashReporter archives 5), so the
        /// bundle stays a few MB even after a crash loop.
        static let maxReports = 5

        /// Per-report cap. A report is normally a few tens of KB. Its stack
        /// sections (Signal/Exception Stack, Signal Context si_addr/pc/lr,
        /// MetricKit Call Stack) sit at the END of the file, and it is the TAIL
        /// that is kept, so the cap never cuts the part the report exists for -
        /// it only stops a pathological file (a huge breadcrumb or log tail)
        /// from bloating the zip. The header/phase lines at the top of an
        /// oversized report are what gets lost, and the same crash is also
        /// described by the contexts and breadcrumbs in the bundle.
        static let tailBytes = 512 * 1024

        /// True when `name` is a crash report this app writes.
        static func isReportName(_ name: String) -> Bool {
            guard name.hasPrefix(namePrefix), name.hasSuffix(nameSuffix) else { return false }
            let stem = name.dropFirst(namePrefix.count).dropLast(nameSuffix.count)
            return !stem.isEmpty
        }

        /// The reports actually present in `directory`, newest first, at most
        /// `limit`. A missing directory, an unreadable one, or a non-file entry
        /// named like a report yields no entry - a missing report must never
        /// fail the export.
        static func reports(in directory: URL, limit: Int = maxReports) -> [URL] {
            let fm = FileManager.default
            guard let entries = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }
            return entries
                .filter { isReportName($0.lastPathComponent) }
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                // crash-yyyyMMdd-HHmmss sorts chronologically, so name order is
                // time order; newest first like the Logs UI lists them.
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
                .prefix(max(0, limit))
                .map { $0 }
        }
    }
}
