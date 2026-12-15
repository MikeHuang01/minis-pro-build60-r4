#!/usr/bin/env swift
// swift src/ios/MinisTests/Standalone/BackgroundOwnershipTests.swift
// Compile the shipping grant owner and continued expiry method, substituting
// only fake system APIs. The fake deliberately preserves late callbacks.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ relative: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
}
func extract(_ source: String, _ start: String, _ end: String) -> String {
    guard let a = source.range(of: start),
          let b = source.range(of: end, range: a.upperBound..<source.endIndex) else {
        fatalError("Missing production block: \(start)")
    }
    return String(source[a.upperBound..<b.lowerBound])
}
let bg = try source("Agent/Chat/AIChatViewModel+BackgroundTask.swift")
let vm = try source("Agent/Chat/AIChatViewModel.swift")
let manager = try source("Agent/Background/BackgroundKeepAliveManager.swift")
let owner = extract(bg, "// BEGIN AgentBackgroundTaskSlot", "// END AgentBackgroundTaskSlot")
let expiry = extract(manager, "private func continuedTaskExpired(id: String) {", "\n    func finishContinuedTask(")
precondition(vm.contains("let backgroundTaskSlot = AgentBackgroundTaskSlot()"))
precondition(bg.contains("let started = backgroundTaskSlot.begin { [weak self] grant in"))
precondition(bg.contains("defer { grant.end() }") && !bg.contains("backgroundTaskID"))
precondition(bg.contains("self.backgroundTaskSlot.releaseIfCurrent(grant) else { return }"))
precondition(bg.contains("self.endBackgroundProcessing(backgroundTimeExpired: true)"))

let harness = #"""
import Foundation
struct UIBackgroundTaskIdentifier: Equatable {
    let rawValue: Int
    static let invalid = Self(rawValue: -1)
}
@MainActor final class UIApplication {
    static let shared = UIApplication()
    var next = 1
    var callbacks: [@MainActor () -> Void] = []
    var ended: [Int] = []
    func beginBackgroundTask(withName: String, expirationHandler: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        callbacks.append(expirationHandler)
        defer { next += 1 }
        return .init(rawValue: next)
    }
    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) { ended.append(id.rawValue) }
}
@MainActor enum AIChatViewModel {
    static var live = 0
    static func noteBackgroundTaskBegan() { live += 1 }
    static func noteBackgroundTaskEnded() { live -= 1; precondition(live >= 0) }
}
struct BGContinuedProcessingTask { let identifier: String }
struct Log { func info(_ message: String) {}; func warning(_ message: String) {} }
@MainActor final class Manager {
    let logger = Log()
    var continuedTask: Any?
    var continuedPendingId: String?
    var continuedUnavailableThisRun = false
    var finishes = 0
    func finishContinuedTask(success: Bool, reason: String) {
        precondition(!success && reason == "expired")
        finishes += 1; continuedTask = nil; continuedPendingId = nil
    }
    func expire(id: String) {
"""# + expiry + "\n}\n" + owner + #"""

@main struct Tests {
    @MainActor static func main() async {
        let app = UIApplication.shared
        let a = AgentBackgroundTaskSlot(), b = AgentBackgroundTaskSlot()
        var expired: [Int] = []
        let record: @MainActor (AgentBackgroundTaskSlot.Grant) -> Void = { grant in
            // The handler must not wait for async notification work to end.
            precondition(app.ended.last == grant.id.rawValue)
            expired.append(grant.id.rawValue)
        }
        let first = a.begin(onExpiry: record)!
        let second = b.begin(onExpiry: record)!
        precondition(a.begin(onExpiry: record) == nil && app.callbacks.count == 2)
        precondition(!b.releaseIfCurrent(first) && AIChatViewModel.live == 2)
        // A completes but notification work still owns its grant. A new turn
        // starts before the old expiry callback and B is still running.
        precondition(a.releaseIfCurrent(first))
        let third = a.begin(onExpiry: record)!
        app.callbacks[0](); app.callbacks[0](); first.end()
        precondition(expired.isEmpty && a.current === third && b.current === second)
        precondition(AIChatViewModel.live == 2 && app.ended == [1])
        app.callbacks[1](); app.callbacks[1]()
        precondition(expired == [2] && AIChatViewModel.live == 1)
        precondition(b.releaseIfCurrent(second))
        // Simulate a re-arm and OS identifier reuse, followed by a late
        // callback and a stale continued-processing fallback on that VM.
        app.next = 2
        let reused = b.begin(onExpiry: record)!
        app.callbacks[1]()
        precondition(!b.releaseIfCurrent(second) && b.current === reused)
        precondition(a.releaseIfCurrent(third) && third.end())
        app.callbacks[2]()
        precondition(expired == [2] && AIChatViewModel.live == 1)
        app.callbacks[3]()
        precondition(b.releaseIfCurrent(reused) && !reused.end())
        precondition(expired == [2, 2] && app.ended == [1, 2, 3, 2])
        app.next = -1
        precondition(a.begin(onExpiry: record) == nil && a.current == nil)
        app.callbacks[4]()
        precondition(AIChatViewModel.live == 0 && app.ended.count == 4)
        app.next = 10
        var orphan: AgentBackgroundTaskSlot? = AgentBackgroundTaskSlot()
        _ = orphan!.begin(onExpiry: record)
        orphan = nil
        app.callbacks[5]()
        await Task.yield()
        precondition(app.ended == [1, 2, 3, 2, 10] && AIChatViewModel.live == 0)
        precondition(expired == [2, 2])
        let manager = Manager()
        manager.continuedPendingId = "new"
        manager.expire(id: "old")
        precondition(!manager.continuedUnavailableThisRun && manager.finishes == 0)
        manager.expire(id: "new")
        precondition(manager.finishes == 1 && manager.continuedUnavailableThisRun)
        manager.continuedUnavailableThisRun = false
        manager.continuedTask = BGContinuedProcessingTask(identifier: "running")
        manager.expire(id: "new")
        precondition(manager.finishes == 1 && !manager.continuedUnavailableThisRun)
        manager.expire(id: "running"); manager.expire(id: "running")
        precondition(manager.finishes == 2)
        print("PASS: grant ownership, overlapping VMs, delayed expiry, ID reuse, refusal, teardown, continued-task identity")
    }
}
"""#

func run(_ path: String, _ args: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw NSError(domain: "BackgroundOwnershipTests", code: Int(process.terminationStatus)) }
}
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bg-owner-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }
let src = tmp.appendingPathComponent("OwnerTests.swift"), bin = tmp.appendingPathComponent("tests")
try harness.write(to: src, atomically: true, encoding: .utf8)
try run("/usr/bin/env", ["swiftc", "-parse-as-library", src.path, "-o", bin.path])
try run(bin.path, [])
