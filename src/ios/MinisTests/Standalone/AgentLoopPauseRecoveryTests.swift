#!/usr/bin/env swift
// Regression tests for the shipping agent pause gate and foreground recovery
// state predicate. Run on macOS: swift src/ios/MinisTests/Standalone/AgentLoopPauseRecoveryTests.swift
import Foundation

let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let implURL = iosRoot.appendingPathComponent("Agent/Chat/AIChatViewModel+BackgroundTask.swift")
guard let source = try? String(contentsOf: implURL, encoding: .utf8) else {
    print("cannot read \(implURL.path)"); exit(1)
}

func between(_ text: String, _ start: String, _ end: String) -> String? {
    guard let a = text.range(of: start), let b = text.range(of: end, range: a.upperBound..<text.endIndex) else { return nil }
    return String(text[a.lowerBound..<b.lowerBound])
}
var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "  ✅ \(name)" : "  ❌ \(name)")
    if !ok { failures += 1 }
}

final class ResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    func set(_ value: T) { lock.lock(); stored = value; lock.unlock() }
    func get() -> T? { lock.lock(); defer { lock.unlock() }; return stored }
}

func waitWithin<T: Sendable>(_ task: Task<T, Never>, seconds: Double) async -> T? {
    let box = ResultBox<T>()
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached {
        box.set(await task.value)
        semaphore.signal()
    }
    // Never block a Swift-concurrency worker from inside an async test: the
    // tasks under test need that executor to resume and deliver their result.
    return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        Task.detached {
            if semaphore.wait(timeout: .now() + seconds) == .success {
                continuation.resume(returning: box.get())
            } else {
                task.cancel()
                continuation.resume(returning: nil)
            }
        }
    }
}

guard let gate = between(source, "final class AgentWaitContinuation", "/// Pure state predicate shared by the foreground watchdog") ,
      let recovery = between(source, "enum AgentLoopWaitRecovery", "// BEGIN AgentBackgroundTaskSlot") else {
    print("could not extract shipping pause primitives"); exit(1)
}

let harness = """
import Foundation
\(gate)
\(recovery)

final class ResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    func set(_ value: T) { lock.lock(); stored = value; lock.unlock() }
    func get() -> T? { lock.lock(); defer { lock.unlock() }; return stored }
}

func waitWithin<T: Sendable>(_ task: Task<T, Never>, seconds: Double) async -> T? {
    let box = ResultBox<T>()
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached {
        box.set(await task.value)
        semaphore.signal()
    }
    return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        Task.detached {
            if semaphore.wait(timeout: .now() + seconds) == .success {
                continuation.resume(returning: box.get())
            } else {
                task.cancel()
                continuation.resume(returning: nil)
            }
        }
    }
}

@main struct Main {
    static func main() async {
        // A task cancelled while parked must resume without external notification.
        let cancelledGate = AgentWaitContinuation()
        let parked = Task { await cancelledGate.wait(); return "resumed" }
        try? await Task.sleep(nanoseconds: 30_000_000)
        parked.cancel()
        let cancelResult = await waitWithin(parked, seconds: 1)
        print("CANCEL=\\(cancelResult ?? "timeout")")

        // A cancellation that arrives before wait() registers its continuation.
        let earlyGate = AgentWaitContinuation()
        let early = Task { () -> String in
            while !Task.isCancelled { await Task.yield() }
            await earlyGate.wait()
            return "resumed"
        }
        early.cancel()
        let earlyResult = await waitWithin(early, seconds: 1)
        print("PRECANCEL=\\(earlyResult ?? "timeout")")

        // Independent simultaneous gates model concurrent browser_use calls.
        let first = AgentWaitContinuation()
        let second = AgentWaitContinuation()
        let a = Task { await first.wait(); return "a" }
        let b = Task { await second.wait(); return "b" }
        try? await Task.sleep(nanoseconds: 30_000_000)
        let firstWon = first.resume()
        let secondWon = second.resume()
        let firstResult = await waitWithin(a, seconds: 1)
        let secondResult = await waitWithin(b, seconds: 1)
        print("MULTI=\\(firstWon),\\(secondWon),\\(firstResult ?? "timeout")\\(secondResult ?? "timeout")")

        let once = AgentWaitContinuation()
        let onceFirst = once.resume()
        let onceSecond = once.resume()
        print("ONCE=\\(onceFirst),\\(onceSecond)")

        // A foreground wait remains parked only while all three facts say that
        // parking is still required; an active/inactive app or keepalive releases it.
        let shouldWaitInBg = !AgentLoopWaitRecovery.shouldReleaseForegroundWait(backgroundSuspended: true, enhancedBackground: false, appIsBackground: true)
        let releaseOnForeground = AgentLoopWaitRecovery.shouldReleaseForegroundWait(backgroundSuspended: true, enhancedBackground: false, appIsBackground: false)
        let releaseWhenUnsuspended = AgentLoopWaitRecovery.shouldReleaseForegroundWait(backgroundSuspended: false, enhancedBackground: false, appIsBackground: true)
        let releaseWithKeepAlive = AgentLoopWaitRecovery.shouldReleaseForegroundWait(backgroundSuspended: true, enhancedBackground: true, appIsBackground: true)
        print("STATE=\\(shouldWaitInBg),\\(releaseOnForeground),\\(releaseWhenUnsuspended),\\(releaseWithKeepAlive)")
    }
}
"""

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("agent-pause-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }
let main = tmp.appendingPathComponent("main.swift")
let executable = tmp.appendingPathComponent("pause-tests")
try! harness.write(to: main, atomically: true, encoding: .utf8)
let compiler = Process()
compiler.executableURL = URL(fileURLWithPath: "/usr/bin/env")
compiler.arguments = ["swiftc", "-parse-as-library", "-o", executable.path, main.path]
let compilerPipe = Pipe(); compiler.standardOutput = compilerPipe; compiler.standardError = compilerPipe
try! compiler.run()
let compilerData = compilerPipe.fileHandleForReading.readDataToEndOfFile()
compiler.waitUntilExit()
guard compiler.terminationStatus == 0 else {
    print("compile failed:\n\(String(decoding: compilerData, as: UTF8.self))"); exit(1)
}
let runner = Process(); runner.executableURL = executable
let runnerPipe = Pipe(); runner.standardOutput = runnerPipe; runner.standardError = runnerPipe
try! runner.run()
let outputData = runnerPipe.fileHandleForReading.readDataToEndOfFile()
runner.waitUntilExit()
let output = String(decoding: outputData, as: UTF8.self)
print(output)
let results = Dictionary(uniqueKeysWithValues: output.split(separator: "\n").compactMap { line -> (String, String)? in
    guard let eq = line.firstIndex(of: "=") else { return nil }
    return (String(line[..<eq]), String(line[line.index(after: eq)...]))
})
check("task cancellation releases a parked checked continuation", results["CANCEL"] == "resumed")
check("cancellation before continuation registration does not hang", results["PRECANCEL"] == "resumed")
check("independent concurrent waiters both resume", results["MULTI"] == "true,true,ab")
check("a gate can only be completed once", results["ONCE"] == "true,false")
check("foreground state recovery releases only when a release condition is met", results["STATE"] == "true,true,true,true")

// Source contracts around the UIApplication lifecycle and takeover settlement.
check("foreground recovery listens to both lifecycle edges",
      source.contains("UIApplication.willEnterForegroundNotification") && source.contains("UIApplication.didBecomeActiveNotification"))
check("foreground registration and watchdog both re-check actual application state",
      source.contains("pre-registration-state-check") && source.contains("post-registration-state-check")
      && source.contains("foreground-watchdog") && source.contains("UIApplication.shared.applicationState == .background"))
check("foreground observers and watchdog are removed in the idempotent settlement funnel",
      source.contains("NotificationCenter.default.removeObserver(observer)")
      && source.contains("foregroundActiveObserver = nil") && source.contains("foregroundWatchdogTask = nil"))
check("browser wait checks cancellation before screenshot side effects",
      source.contains("browserTakeover cancelled id=") && source.contains("midActionTakeover cancelled; screenshot skipped"))
check("concurrent browser pauses use per-wait continuation and timeout maps",
      source.contains("midActionTakeoverContinuations[waitId] = gate")
      && source.contains("midActionTakeoverTimeoutTasks[waitId] = timeoutTask")
      && source.contains("for id in Array(midActionTakeoverContinuations.keys)"))
check("old singleton mid-action continuation is gone",
      !source.contains("midActionTakeoverContinuation =") && !source.contains("takeoverTimeoutTask ="))

print(failures == 0 ? "✅ ALL PASSED" : "❌ \\(failures) FAILURE(S)")
exit(failures == 0 && runner.terminationStatus == 0 ? 0 : 1)
