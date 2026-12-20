import Foundation

// Ported from upstream OpenMinis v1.17 src/ios/Diagnostics/ResourceSampler.swift
// (the `ISHDiagFormat` / `ISHDiagLog` pair, everything from `// BEGIN ISHDiagFormat`
// to the end of that file). The five Network files that log through
// `ISHDiagLog.shared.note(...)` need it, and the fork's ResourceSampler.swift is a
// 121-line precursor that has neither type.
//
// Fork differences (all deliberate, no behaviour change for the Network module):
//   * `minis_ish_diag_counters()` / `minis_netpool_counters()` -> ISHDiagCProbes,
//     which returns empty strings: the fork's deps/ish has no diag probes, so the
//     iSH and LLM-pool sections of a snapshot are simply left out.
//   * `ISHKernel.shared.liveGuestProcessCount()` -> 0 (that probe is upstream-only).

// BEGIN ISHDiagFormat
/// [FEAT-261027-15] The text of `diag-probes.log`, pure so it can be tested:
/// iSH's counters ("key=value ..." from kernel/diag.c) turned into deltas,
/// the network failure tally and the launch line. Numbers, enum-like names
/// and thread names only - no URL, host, path or command line ever reaches it.
enum ISHDiagFormat {
    /// The log is rotated past this size (one older copy is kept).
    static let maxLogBytes = 256 * 1024

    /// "a=1 b=22 ..." to a dictionary; anything that is not key=integer is skipped.
    static func parse(_ text: String) -> [String: Int64] {
        var out: [String: Int64] = [:]
        for token in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            guard let eq = token.firstIndex(of: "="), eq != token.startIndex,
                  let value = Int64(token[token.index(after: eq)...]) else { continue }
            out[String(token[..<eq])] = value
        }
        return out
    }

    /// Gauges are shown as they are; every other key as its growth since `old`.
    static let gauges: Set<String> = ["procs", "peak_procs", "node", "peak_node", "aot_images", "aot_rejected",
                                      // [FEAT-261027-20] LLM session pool
                                      "size", "inuse"]

    /// The keys that changed, sorted, as "key=value" (gauges) or "key=+delta".
    /// Empty when nothing moved.
    static func delta(old: [String: Int64], new: [String: Int64]) -> String {
        var parts: [String] = []
        for key in new.keys.sorted() {
            let value = new[key] ?? 0
            if gauges.contains(key) {
                if old[key] != value { parts.append("\(key)=\(value)") }
            } else {
                let step = value - (old[key] ?? 0)
                if step != 0 { parts.append("\(key)=+\(step)") }
            }
        }
        return parts.joined(separator: " ")
    }

    /// A failed URLSession task: its error domain shortened, the code, and
    /// whether it ended in the TLS handshake (Secure Transport / CFNetwork
    /// SSL codes) - the BoringSSL teardown runs on exactly those.
    static func netKey(domain: String, code: Int) -> String {
        let short: String
        switch domain {
        case NSURLErrorDomain: short = "url"
        case "kCFErrorDomainCFNetwork": short = "cf"
        case NSPOSIXErrorDomain: short = "posix"
        case NSOSStatusErrorDomain: short = "os"
        default: short = "other"
        }
        return "\(short)\(code)"
    }

    static func isHandshake(domain: String, code: Int) -> Bool {
        if domain == NSURLErrorDomain { return (-1206 ... -1200).contains(code) }   // secure connection failed .. client certificate required
        return (-9899 ... -9800).contains(code)                                      // errSSL*
    }

    /// "net url-1005=3 url-1200=1 hs=1 hs_procs_max=4": failures by code since
    /// the last line, handshake failures and the most guest processes seen at one.
    static func netLine(counts: [String: Int], handshakes: Int, handshakeProcsMax: Int) -> String {
        guard !counts.isEmpty else { return "" }
        let body = counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: " ")
        return "net \(body) hs=\(handshakes) hs_procs_max=\(handshakeProcsMax)"
    }

    /// [FEAT-261027-20] The periodic line: one section per source, each left
    /// out when nothing in it moved; nil when nothing moved at all.
    ///   snap why=5min thermal=1 ish: execs=+4 ... | pool: acq=+12 hit=+10 ... | net url-1005=3 hs=0 hs_procs_max=0
    static func snapshotLine(reason: String, thermal: Int, ish: String, pool: String, net: String) -> String? {
        var sections: [String] = []
        if !ish.isEmpty { sections.append("ish: \(ish)") }
        if !pool.isEmpty { sections.append("pool: \(pool)") }
        if !net.isEmpty { sections.append(net) }
        guard !sections.isEmpty else { return nil }
        return "snap why=\(reason) thermal=\(thermal) " + sections.joined(separator: " | ")
    }

    struct LastRun: Codable, Equatable {
        var build: String
        var os: String
        var machine: String
        var startedAt: Double
        var lastAt: Double
        var counters: [String: Int64]
        var aot: Bool
        var thermal: Int
    }

    /// The previous run, one line, at launch.
    static func launchLine(previous: LastRun?, abnormal: Bool, crashedInKernel: String) -> String {
        guard let p = previous else { return "launch prev=none abnormal=\(abnormal)" }
        let c = p.counters
        return "launch prev_build=\(p.build) prev_os=\(p.os) machine=\(p.machine) abnormal=\(abnormal)"
            + " crash_thread_in_kernel=\(crashedInKernel)"
            + " ran_s=\(Int(max(0, p.lastAt - p.startedAt)))"
            + " node_default=\(c["node_default"] ?? 0) node_jitless=\(c["node_jitless"] ?? 0)"
            + " aot=\(p.aot) peak_procs=\(c["peak_procs"] ?? 0) peak_node=\(c["peak_node"] ?? 0) thermal=\(p.thermal)"
    }

    /// From the previous run's crash context: whether the crashing thread was
    /// running iSH kernel code ("yes" / "no"), or "n/a" without an iSH line.
    static func crashedInKernel(context: String) -> String {
        guard let line = context.split(separator: "\n").first(where: { $0.hasPrefix("[ish-diag] thread=") }) else { return "n/a" }
        return line.contains(" in_kernel=yes") ? "yes" : "no"
    }

    /// [FEAT-261030-03] The previous run's crash context lines that belong
    /// next to the launch line: the signal line and the LLM pool state at the
    /// crash (`[net-pool]` counters, `[net-fail]` recent failures), each
    /// prefixed "prev_crash ". Before this the log's last line about a crashed
    /// run was the launch line written after it, which said nothing of the
    /// pool at the moment of the crash.
    /// [FEAT-261107-03] Also the PC=0 / BoringSSL diagnostics: canaries,
    /// registers, regions, thread, network environment, gauges, recent
    /// network events (CrashSignalHandler.m DiagCore).
    static let previousCrashPrefixes = ["signal=", "[net-pool]", "[net-fail]", "[diag]", "[gauges]", "[canary]",
                                        "[net-env]", "[regs]", "[net-ev]", "[thread]", "[region]",
                                        // [FEAT-261107-04/07] guard pages
                                        "[guard]", "[guard-state]", "[fault-bt]",
                                        // [FEAT-261107-06] path / gate / teardown timing
                                        "[net-timing]"]

    static func previousCrashLines(context: String) -> [String] {
        context.split(separator: "\n").compactMap { line in
            guard previousCrashPrefixes.contains(where: { line.hasPrefix($0) }) else { return nil }
            return "prev_crash " + line
        }
    }

    // MARK: [FEAT-261107-06] The crashed run's tail, kept apart (INV-261107-05)

    /// Crash tails kept ("diag-probes.crash-<yyyyMMdd-HHmmss>.log").
    static let crashTailKeep = 3
    static let crashTailPrefix = "diag-probes.crash-"

    /// The last `maxBytes` of the rotated copy followed by the current log,
    /// starting at a line boundary: what the crashed run left behind.
    static func crashTail(rotated: Data, current: Data, maxBytes: Int = maxLogBytes) -> Data {
        let all = rotated + current
        guard all.count > maxBytes else { return all }
        let cut = all.suffix(maxBytes)
        guard let nl = cut.firstIndex(of: 0x0A) else { return Data(cut) }
        return Data(cut[cut.index(after: nl)...])
    }

    /// The crash tails to delete so that the newest `keep` remain (names sort by time).
    static func crashTailsToDelete(_ names: [String], keep: Int = crashTailKeep) -> [String] {
        let tails = names.filter { $0.hasPrefix(crashTailPrefix) && $0.hasSuffix(".log") }.sorted(by: >)
        return Array(tails.dropFirst(keep))
    }
}
// END ISHDiagFormat

/// [FEAT-261027-15] Always-on diagnostic log, `Library/Logs/diag-probes.log`
/// (the daily log is off by default, so this does not go through AppLogger):
/// a launch line about the previous run, then iSH counter deltas every 5 min
/// while guest processes run and on memory warnings, thermal changes and
/// app switches, plus a tally of failed network tasks. A few KB an hour; part
/// of the Crash Diagnostics export. The iSH section is there only when the
/// iSH build has its probes.
/// [FEAT-261027-20] Also the LLM streaming session pool: its counters as a
/// "pool:" section of the same snapshot, and its failed requests and retries
/// as they happen (`note`).
final class ISHDiagLog {
    static let shared = ISHDiagLog()

    /// Every this many ResourceSampler ticks (15 s): 5 min.
    static let ticksPerSnapshot = 20

    private let queue = DispatchQueue(label: "com.minis.ishDiag", qos: .utility)
    private var last: [String: Int64] = [:]
    private var lastPool: [String: Int64] = [:]
    private var ticks = 0
    private let startedAt = Date().timeIntervalSince1970
    private var observers: [NSObjectProtocol] = []

    private let netLock = NSLock()
    private var netCounts: [String: Int] = [:]
    private var netHandshakes = 0
    private var netHandshakeProcsMax = 0

    private init() {}

    static var logURL: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/diag-probes.log")
    }
    private static var lastRunURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("diag_last_run.json")
    }

    /// Once, at launch, after the previous run was classified.
    func start(previousRunAbnormal: Bool, previousContextPath: String) {
        let context = (try? String(contentsOfFile: previousContextPath, encoding: .utf8)) ?? ""
        let previous = (try? Data(contentsOf: Self.lastRunURL)).flatMap { try? JSONDecoder().decode(ISHDiagFormat.LastRun.self, from: $0) }
        let line = ISHDiagFormat.launchLine(previous: previous, abnormal: previousRunAbnormal,
                                            crashedInKernel: ISHDiagFormat.crashedInKernel(context: context))
        let crashLines = ISHDiagFormat.previousCrashLines(context: context)
        queue.async {
            // [FEAT-261107-06] Before this run writes (and rotates) anything:
            // the 11-07 14:18 crash window had been rotated away by the time
            // the log was read.
            if previousRunAbnormal { self.saveCrashTail() }
            self.append(line)
            for l in crashLines { self.append(l) }
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.snapshot(reason: "thermal")
        })
        observers.append(center.addObserver(forName: AppLifecycle.didReceiveMemoryWarning, object: nil, queue: nil) { [weak self] _ in
            self?.snapshot(reason: "memory")
        })
    }

    /// From ResourceSampler's tick (its queue): a snapshot every 5 min. It
    /// writes a line only when something moved (guest processes ran, LLM
    /// streams went out).
    func tick(guestProcesses: Int32) {
        ticks += 1
        guard ticks >= Self.ticksPerSnapshot else { return }
        ticks = 0
        snapshot(reason: "5min")
    }

    /// [FEAT-261027-20] An event line as it happens (a failed LLM request, a
    /// retry). Numbers and labels only, like the rest of the file.
    func note(_ line: String) {
        queue.async { self.append(line) }
    }

    func snapshot(reason: String) {
        queue.async { self.writeSnapshot(reason: reason) }
    }

    /// From NetTrail when a task fails (not a cancel). Counts only.
    func noteNetworkFailure(_ error: NSError) {
        let handshake = ISHDiagFormat.isHandshake(domain: error.domain, code: error.code)
        let procs = 0   // fork: no ISHKernel.liveGuestProcessCount (iSH diag probes absent)
        netLock.lock()
        netCounts[ISHDiagFormat.netKey(domain: error.domain, code: error.code), default: 0] += 1
        if handshake {
            netHandshakes += 1
            netHandshakeProcsMax = max(netHandshakeProcsMax, procs)
        }
        netLock.unlock()
    }

    private func writeSnapshot(reason: String) {
        let now = ISHDiagFormat.parse(ISHDiagCProbes.ishCounters())
        let delta = ISHDiagFormat.delta(old: last, new: now)
        last = now
        let pool = ISHDiagFormat.parse(ISHDiagCProbes.netPoolCounters())
        let poolDelta = ISHDiagFormat.delta(old: lastPool, new: pool)
        lastPool = pool
        netLock.lock()
        let net = ISHDiagFormat.netLine(counts: netCounts, handshakes: netHandshakes, handshakeProcsMax: netHandshakeProcsMax)
        netCounts = [:]
        netHandshakes = 0
        netHandshakeProcsMax = 0
        netLock.unlock()
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        if let line = ISHDiagFormat.snapshotLine(reason: reason, thermal: thermal, ish: delta, pool: poolDelta, net: net) {
            append(line)
        }
        let info = Bundle.main.infoDictionary
        let run = ISHDiagFormat.LastRun(
            build: "\(info?["CFBundleShortVersionString"] ?? "?")(\(info?["CFBundleVersion"] ?? "?"))",
            os: "\(DeviceInfo.systemName) \(DeviceInfo.systemVersion)", machine: Self.machine(),
            startedAt: startedAt, lastAt: Date().timeIntervalSince1970, counters: now,
            aot: ISHKernel.isAOJITEnabled(), thermal: thermal)
        if let data = try? JSONEncoder().encode(run) {
            try? data.write(to: Self.lastRunURL, options: Data.WritingOptions.atomic)
        }
    }

    /// [FEAT-261107-06] Copies the previous (abnormally ended) run's tail of
    /// the log to diag-probes.crash-<time of its last line>.log, which is
    /// never rotated; the newest 3 are kept. On `queue`.
    private func saveCrashTail() {
        let url = Self.logURL
        let fm = FileManager.default
        let rotated = (try? Data(contentsOf: url.appendingPathExtension("1"))) ?? Data()
        let current = (try? Data(contentsOf: url)) ?? Data()
        let tail = ISHDiagFormat.crashTail(rotated: rotated, current: current)
        guard !tail.isEmpty else { return }
        let lastAt = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? Date()
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let dir = url.deletingLastPathComponent()
        let name = ISHDiagFormat.crashTailPrefix + df.string(from: lastAt) + ".log"
        try? tail.write(to: dir.appendingPathComponent(name), options: .atomic)
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        for old in ISHDiagFormat.crashTailsToDelete(names) {
            try? fm.removeItem(at: dir.appendingPathComponent(old))
        }
        append("crash_tail saved=\(name) bytes=\(tail.count)")
    }

    private func append(_ line: String) {
        let url = Self.logURL
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > ISHDiagFormat.maxLogBytes {
            let old = url.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
        guard let data = "\(stamp) \(line)\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            // [FIX-261107-01] The throwing API: seekToEndOfFile() / write(_:)
            // raise an ObjC exception on an I/O error, which Swift cannot
            // catch (TestFlight 1.16 (22) Mac crash in ISHDiagLog.append). A
            // line that cannot be written is skipped.
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch {}
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    private static func machine() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
// MARK: - The C probes this fork has

/// The "key=value ..." counters the snapshot reads, from the C shim in
/// `NativeOffloads/MinisDiagShim.m`.
///
/// Upstream reads two C functions of its own: `minis_ish_diag_counters()`
/// (iSH's kernel counters, from `deps/ish kernel/diag.c`) and
/// `minis_netpool_counters()` (the LLM pool counters, from
/// `CrashSignalHandler.m`). This fork has neither: its deps/ish carries no diag
/// probes, and its CrashSignalHandler.m predates the DiagCore block. The shim
/// therefore reports the pool counters it can compute and an empty string for
/// the iSH ones, so the iSH section of a snapshot line is simply absent while
/// the pool section keeps working.
enum ISHDiagCProbes {
    /// iSH's kernel counters. Empty here: no diag probes in this build.
    static func ishCounters() -> String {
        ""
    }

    /// The LLM session pool counters ("acq=12 hit=10 ..."), from the shim.
    static func netPoolCounters() -> String {
        minis_netpool_counters()
    }
}
