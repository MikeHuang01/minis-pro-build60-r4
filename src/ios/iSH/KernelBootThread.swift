//
//  KernelBootThread.swift
//  MinisApp
//
//  [T-kernel-boot-off-main] The one thread the iSH kernel may be booted on.
//
//  Why this file exists
//  --------------------
//  `ISHKernel.bootWithRootPath:` is a long, fully synchronous native routine:
//  fakefs `mount_root`, `become_first_process`, device nodes, the rootfs
//  overlay (file copies + meta.db rows), procfs/devpts, DNS, the fork-memory
//  guard, the memory governor, TTY + stdio, and the native-offload table. It
//  also installs iSH's own signal handlers with a per-thread altstack, and it
//  pins `current->thread = pthread_self()` on the calling thread because that
//  thread becomes init's host thread.
//
//  It used to be kicked off from `AIChatViewModel.ensureKernelBooted()`, which
//  is `@MainActor`: the plain `Task { … }` inherited the main actor, so all of
//  the above ran ON THE MAIN THREAD, inside the SwiftUI transaction that was
//  mounting the chat view. The share sheet routes every incoming file into a
//  fresh chat, so a cold process paid that whole boot on the main thread the
//  moment any file was shared into Minis — and the scene-update watchdog (10 s
//  of wall clock; CPU usage is irrelevant to it) killed the app. That is the
//  "sharing any file into Minis Pro freezes it" report: white screen, then the
//  user swipes to the home screen and finds the app gone.
//
//  Why a dedicated `Thread` and not `Task.detached` / a dispatch queue
//  ------------------------------------------------------------------
//  iSH keeps a thread-local `current` task pointer and treats the booting
//  thread as init's host thread. A Swift-concurrency cooperative thread or a
//  GCD queue thread is REUSED for unrelated work, which would leave iSH's
//  `current` (and init's `pthread_t`) pointing at a thread that now runs
//  something else. A dedicated thread is never reused, so we park it for the
//  life of the process once the boot returns.
//

import Foundation

private let log = AppLogger(category: "KernelBoot")

/// Result of the blocking boot work, handed back to the main actor.
enum KernelBootOutcome {
    case booted
    case failed(String)
    /// A transient gate (not a failed kernel boot) left the dedicated thread idle.
    case retryable(String)
}

/// Runs iSH boot work on one dedicated thread and fans each attempt out to its callers.
enum KernelBootThread {
    private static let lock = NSLock()
    private static let wake = DispatchSemaphore(value: 0)
    /// True once the dedicated iSH host thread exists; it is never replaced.
    private static var started = false
    private static var outcome: KernelBootOutcome?
    private static var pendingWork: (() -> KernelBootOutcome)?
    private static var workInFlight = false
    /// Callers waiting for the boot that is in flight.
    private static var waiters: [(KernelBootOutcome) -> Void] = []
    /// Held so the Thread object outlives its `main` body.
    private static var thread: Thread?

    /// Whether a boot thread has been started (diagnostics only).
    static var hasStarted: Bool {
        lock.lock(); defer { lock.unlock() }
        return started
    }

    /// True while a request is queued or executing; settled work is not running.
    static var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return workInFlight
    }

    /// Run `work` on the dedicated boot thread, then deliver the outcome to
    /// `completion` on the main actor.
    ///
    /// Concurrent callers join the current attempt. A retryable result leaves
    /// the same dedicated thread parked for a later request; permanent success
    /// and failures retain the existing one-shot result semantics.
    ///
    /// - Parameters:
    ///   - work: blocking native work, run only on the dedicated iSH host thread.
    ///   - completion: runs on the main actor; safe to publish `@Published`.
    static func perform(work: @escaping () -> KernelBootOutcome,
                        completion: @escaping @MainActor (KernelBootOutcome) -> Void) {
        lock.lock()
        if let outcome {
            lock.unlock()
            let settled = outcome
            Task { @MainActor in completion(settled) }
            return
        }
        // The closure must be `Void`-returning; `Task { … }` returns a Task.
        let waiting: (KernelBootOutcome) -> Void = { result in
            Task { @MainActor in
                completion(result)
            }
        }
        waiters.append(waiting)
        guard !workInFlight else {
            lock.unlock()
            log.info("[KernelBootThread] joining the boot already in flight")
            return
        }
        workInFlight = true
        pendingWork = work
        let startWorker = !started
        if startWorker { started = true }
        lock.unlock()

        if startWorker {
            let worker = Thread {
                while true {
                    KernelBootThread.wake.wait()
                    KernelBootThread.lock.lock()
                    let next = KernelBootThread.pendingWork
                    KernelBootThread.pendingWork = nil
                    KernelBootThread.lock.unlock()
                    guard let next else { continue }
                    let result = next()
                    KernelBootThread.settle(result)
                    if case .retryable = result { continue }
                    // 成功或真正的失败终结一次性启动；该宿主线程仍留给 iSH init。
                    DispatchSemaphore(value: 0).wait()
                }
            }
            worker.name = "com.openminis.ish.kernel-boot"
            // 启动链会进入 fakefs、内核代码和 SQLite，保留足够的原生栈空间。
            worker.stackSize = 4 << 20
            worker.qualityOfService = .userInitiated
            lock.lock()
            thread = worker
            lock.unlock()
            log.info("[KernelBootThread] starting the dedicated boot thread")
            worker.start()
        }
        wake.signal()
    }

    /// Record the attempt and answer its waiters; transient gates can be retried.
    private static func settle(_ result: KernelBootOutcome) {
        lock.lock()
        guard outcome == nil, workInFlight else { lock.unlock(); return }
        if case .retryable = result {
            outcome = nil
        } else {
            outcome = result
        }
        workInFlight = false
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        log.info("[KernelBootThread] settled with \(pending.count) waiter(s)")
        for deliver in pending { deliver(result) }
    }
}
