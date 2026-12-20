import Foundation

// Ported verbatim from upstream OpenMinis v1.17 src/ios/Shared/DeviceIdentity.swift
// (the `protected-data-core` block, `ProtectedDataGate` and `LaunchDiagnostics`).
// In upstream it lives at the end of DeviceIdentity.swift because the Shared
// group is not a synchronized folder there; this fork needs the same symbols
// for Settings > Network (NetworkHub reads `ProtectedDataGate.isAvailable` and
// waits on it before touching UserDefaults), so they are their own file here.

// BEGIN protected-data-core
/// What one read of protected data found.
enum ProtectedRead<Value> {
    /// Read (and decoded).
    case value(Value)
    /// Genuinely not there: defaults are correct.
    case missing
    /// There, or possibly there, but not readable now (protection class
    /// locked, Keychain refusing, I/O error). Never a reason to use defaults.
    case unreadable(String)
    /// Readable but not decodable. Not a reason to overwrite it either.
    case corrupt(String)

    var value: Value? { if case .value(let v) = self { return v }; return nil }
    var isUnreadable: Bool { if case .unreadable = self { return true }; return false }
    /// A short word for logs.
    var label: String {
        switch self {
        case .value: return "ok"
        case .missing: return "missing"
        case .unreadable(let why): return "unreadable(\(why))"
        case .corrupt(let why): return "corrupt(\(why))"
        }
    }
    func map<T>(_ f: (Value) throws -> T) -> ProtectedRead<T> {
        switch self {
        case .value(let v):
            do { return .value(try f(v)) } catch { return .corrupt(String(describing: error)) }
        case .missing: return .missing
        case .unreadable(let why): return .unreadable(why)
        case .corrupt(let why): return .corrupt(why)
        }
    }
}

enum ProtectedFile {
    /// Reads `url`, telling a missing file from one that cannot be read now.
    /// `exists` and `read` are injectable so the decision can be tested.
    static func read(_ url: URL,
                     exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
                     read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> ProtectedRead<Data> {
        guard exists(url) else { return .missing }
        do {
            return .value(try read(url))
        } catch {
            // Deleted between the two calls: really missing.
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoSuchFileError { return .missing }
            if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOENT) { return .missing }
            return .unreadable("\(ns.domain) \(ns.code)")
        }
    }

    /// `read`, then JSON-decode.
    static func decode<T: Decodable>(_ type: T.Type, from url: URL,
                                     decoder: JSONDecoder = JSONDecoder(),
                                     exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
                                     read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> ProtectedRead<T> {
        Self.read(url, exists: exists, read: read).map { try decoder.decode(T.self, from: $0) }
    }

    /// `read` as UTF-8 text.
    static func text(_ url: URL,
                     exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
                     read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> ProtectedRead<String> {
        switch Self.read(url, exists: exists, read: read) {
        case .value(let d):
            guard let s = String(data: d, encoding: .utf8) else { return .corrupt("not UTF-8") }
            return .value(s)
        case .missing: return .missing
        case .unreadable(let why): return .unreadable(why)
        case .corrupt(let why): return .corrupt(why)
        }
    }
}

enum ProtectedKeychain {
    static let success: Int32 = 0
    static let itemNotFound: Int32 = -25300          // errSecItemNotFound
    static let interactionNotAllowed: Int32 = -25308 // errSecInteractionNotAllowed

    /// A SecItemCopyMatching status and its result. Only errSecItemNotFound
    /// is "absent"; every other failure, -25308 first of all, is "cannot
    /// tell now".
    static func classify(status: Int32, data: Data?) -> ProtectedRead<Data> {
        switch status {
        case success:
            guard let data else { return .corrupt("no data") }
            return .value(data)
        case itemNotFound:
            return .missing
        default:
            return .unreadable("OSStatus \(status)")
        }
    }
}

/// What a store does with one read of its file. Shared by every store that
/// loads through the gate, so they cannot drift apart.
enum ProtectedLoadDecision<Value> {
    /// Use what was read.
    case use(Value)
    /// No file: start empty / with defaults, and saving is fine.
    case startEmpty
    /// Unlocked but undecodable: move the bytes aside, then start empty
    /// (blocking writes forever would leave the store unusable).
    case setAsideCorrupt(String)
    /// Not readable now: keep nothing, save nothing, wait for the gate.
    case wait(String)

    var isWaiting: Bool { if case .wait = self { return true }; return false }

    static func decide(_ read: ProtectedRead<Value>, protectedDataAvailable: Bool) -> ProtectedLoadDecision<Value> {
        switch read {
        case .value(let v): return .use(v)
        case .missing: return .startEmpty
        case .corrupt(let why):
            // Locked data can look corrupt (a partial read); only trust
            // "corrupt" once the device is unlocked.
            return protectedDataAvailable ? .setAsideCorrupt(why) : .wait(why)
        case .unreadable(let why): return .wait(why)
        }
    }
}

/// The waiting state machine behind `ProtectedDataGate`: work queued while
/// protected data is locked runs once, in order, when it opens. Not thread
/// safe on its own; the gate serializes it.
final class ProtectedDataWaiter {
    private(set) var isAvailable: Bool
    private var pending: [(label: String, run: () -> Void)] = []

    init(isAvailable: Bool) { self.isAvailable = isAvailable }

    var waitingLabels: [String] { pending.map(\.label) }

    /// Runs `body` now when available (returns true), otherwise once it opens.
    @discardableResult
    func whenAvailable(_ label: String, _ body: @escaping () -> Void) -> Bool {
        if isAvailable { body(); return true }
        pending.append((label, body))
        return false
    }

    /// Opens; runs and clears what was waiting. Returns their labels.
    /// Opening twice runs nothing the second time.
    @discardableResult
    func markAvailable() -> [String] {
        guard !isAvailable else { return [] }
        isAvailable = true
        let run = pending
        pending.removeAll()
        for item in run { item.run() }
        return run.map(\.label)
    }

    func markUnavailable() { isAvailable = false }
}
// END protected-data-core

/// The app-wide answer to "can protected data be read yet?", and the place a
/// store that found its data unreadable waits.
///
/// Opens on `protectedDataDidBecomeAvailable`, and on `didBecomeActive`
/// (a foreground app runs on an unlocked device; it also covers an unlock
/// that happened before the observer existed), each confirmed by reading
/// the class C sentinel. Never closes again: class C data stays readable
/// until the next reboot, whatever the lock screen does.
enum ProtectedDataGate {
    private static let logger = AppLogger(category: "ProtectedData")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var waiter: ProtectedDataWaiter?
    nonisolated(unsafe) private static var observers: [NSObjectProtocol] = []
    nonisolated(unsafe) private static var startedAt = Date()

    /// Posted on the main thread when the gate opens.
    static let didOpen = Notification.Name("MinisProtectedDataGateDidOpen")

    /// True once protected data can be read. Thread safe; the first call
    /// probes.
    static var isAvailable: Bool {
        lock.lock(); defer { lock.unlock() }
        return current().isAvailable
    }

    /// Runs `body` on the main thread - soon (never inline, so a caller in
    /// the middle of a load is not re-entered) if protected data is readable,
    /// otherwise once it becomes readable. `label` names it in the log.
    static func whenAvailable(_ label: String, _ body: @escaping @MainActor () -> Void) {
        lock.lock()
        let w = current()
        let now = w.isAvailable
        if !now {
            w.whenAvailable(label) { DispatchQueue.main.async { MainActor.assumeIsolated { body() } } }
        }
        lock.unlock()
        if now {
            DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
        } else {
            logger.warning("[ProtectedData] \(label): data is protected until the device is unlocked - waiting")
        }
    }

    /// Async form of `whenAvailable`.
    static func waitUntilAvailable(_ label: String) async {
        if isAvailable { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            whenAvailable(label) { c.resume() }
        }
    }

    /// Installs the observers. Called from App.init; safe to call again.
    static func start() {
        lock.lock()
        _ = current()
        let first = observers.isEmpty
        lock.unlock()
        guard first else { return }
        let center = NotificationCenter.default
        let add: (Notification.Name, String) -> Void = { name, why in
            let o = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { open(reason: why) }
            }
            lock.lock(); observers.append(o); lock.unlock()
        }
        add(AppLifecycle.protectedDataDidBecomeAvailable, "protectedDataDidBecomeAvailable")
        add(AppLifecycle.didBecomeActive, "didBecomeActive")
        let closing = center.addObserver(forName: AppLifecycle.protectedDataWillBecomeUnavailable,
                                         object: nil, queue: .main) { _ in
            // Class C data stays readable while the device locks again; only
            // record it, so the launch diagnostics show the sequence.
            LaunchDiagnostics.note("protectedDataWillBecomeUnavailable")
        }
        lock.lock(); observers.append(closing); lock.unlock()
    }

    @MainActor
    private static func open(reason: String) {
        lock.lock()
        let w = current()
        let wasOpen = w.isAvailable
        let waiting = w.waitingLabels
        lock.unlock()
        guard !wasOpen else { return }
        // Confirm with the sentinel: the data this gate is about is class C.
        guard sentinelReadable() else {
            logger.warning("[ProtectedData] \(reason) but the sentinel is still unreadable - staying closed")
            return
        }
        lock.lock()
        let ran = w.markAvailable()
        lock.unlock()
        let after = String(format: "%.1f", Date().timeIntervalSince(startedAt))
        logger.info("[ProtectedData] open (\(reason), \(after)s after launch); resuming \(ran.count) waiting: \(waiting.joined(separator: ", "))")
        LaunchDiagnostics.note("open reason=\(reason) after=\(after)s resumed=[\(waiting.joined(separator: ","))]")
        NotificationCenter.default.post(name: didOpen, object: nil)
    }

    /// Caller holds `lock`.
    private static func current() -> ProtectedDataWaiter {
        if let w = waiter { return w }
        let available = probe()
        let w = ProtectedDataWaiter(isAvailable: available)
        waiter = w
        startedAt = Date()
        if !available {
            logger.warning("[ProtectedData] launched before the first unlock: protected files, Keychain and UserDefaults are not readable yet")
        }
        return w
    }

    /// A small sentinel file with the protection class of the app's data
    /// (complete until first user authentication).
    ///
    /// NOT `UIApplication.isProtectedDataAvailable`: that follows class A
    /// (complete) protection and turns false every time the device locks,
    /// also long after the first unlock - a background launch on a locked
    /// phone (a scheduled task firing) would then wait for the next unlock
    /// for data it can read perfectly well.
    private static func probe() -> Bool {
        sentinelReadable()
    }

    static func sentinelReadable() -> Bool {
        guard let lib = Optional(AppDirectories.library) else { return true }
        let url = lib.appendingPathComponent(".protected-data-probe")
        if FileManager.default.fileExists(atPath: url.path) {
            return (try? Data(contentsOf: url)) != nil
        }
        do {
            try Data([1]).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }
}

/// [FIX-261019-19] One line per launch stage, kept for the last 20 launches
/// in Library/Logs/launch-diagnostics.log, written whatever the logging
/// switch says (that switch is itself a UserDefaults value, unreadable in
/// exactly the launches this is for). The file has no data protection so it
/// can be written before the first unlock; it holds no user data.
enum LaunchDiagnostics {
    private static let lock = NSLock()
    private static let pid = ProcessInfo.processInfo.processIdentifier
    private static let maxLaunches = 20

    static var fileURL: URL? {
        AppDirectories.library
            .appendingPathComponent("Logs/launch-diagnostics.log")
    }

    /// A line for this launch: time, pid, the stage and what it saw.
    static func note(_ stage: String) {
        guard let url = fileURL else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) pid=\(pid) \(stage)"
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        lines.append(line)
        lines = trimmed(lines, keepingLaunches: maxLaunches)
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        try? data.write(to: url, options: [.atomic, .noFileProtection])
    }

    /// Keeps the lines of the last `n` pids (a launch is a run of lines with
    /// one pid).
    static func trimmed(_ lines: [String], keepingLaunches n: Int) -> [String] {
        var pids: [String] = []
        for l in lines {
            guard let p = l.split(separator: " ").dropFirst().first.map(String.init) else { continue }
            if pids.last != p { pids.append(p) }
        }
        guard pids.count > n else { return lines }
        let keep = Set(pids.suffix(n))
        return lines.filter { l in l.split(separator: " ").dropFirst().first.map { keep.contains(String($0)) } ?? false }
    }
}
