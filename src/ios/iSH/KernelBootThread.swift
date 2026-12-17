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
}

/// Runs the iSH boot exactly once, on a dedicated, never-reused thread, and
/// fans the single outcome out to every caller that asked (a chat view mounting
/// and the terminal opening can race on it).
enum KernelBootThread {
    private static let lock = NSLock()
    private static var started = false
    private static var outcome: KernelBootOutcome?
    /// Callers waiting for the boot that is in flight.
    private static var waiters: [(KernelBootOutcome) -> Void] = []
    /// Held so the Thread object outlives its `main` body.
    private static var thread: Thread?

    /// Whether a boot thread has been started (diagnostics only).
    static var hasStarted: Bool {
        lock.lock(); defer { lock.unlock() }
        return started
    }

    /// True only while the irreversible native boot call is still executing.
    /// A failed/completed boot is not "running"; its settled outcome remains
    /// available to later callers as before.
    static var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return started && outcome == nil
    }

    /// Run `work` on the dedicated boot thread, then deliver the outcome to
    /// `completion` on the main actor.
    ///
    /// The first caller starts the boot; every later caller — including one that
    /// arrives while the boot is still running — is answered from the same
    /// single outcome, so no caller is told "failed" merely because it was not
    /// the first to ask.
    ///
    /// - Parameters:
    ///   - work: the blocking native work. Runs off the main thread, exactly
    ///     once per process.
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
        // Not settled yet: either start the boot, or join the one in flight.
        // The closure must be `Void`-returning; `Task { … }` returns a Task, so
        // the body has to be a statement, not an expression.
        let waiting: (KernelBootOutcome) -> Void = { result in
            Task { @MainActor in
                completion(result)
            }
        }
        waiters.append(waiting)
        guard !started else {
            lock.unlock()
            log.info("[KernelBootThread] joining the boot already in flight")
            return
        }
        started = true
        lock.unlock()

        let worker = Thread {
            let result = work()
            KernelBootThread.settle(result)
            // Park forever. This thread is init's host thread and must outlive
            // the boot; it runs no guest code of its own (iSH gives every child
            // process its own pthread), so idling is both sufficient and
            // required. Never returns.
            DispatchSemaphore(value: 0).wait()
        }
        worker.name = "com.openminis.ish.kernel-boot"
        // The boot descends through fakefs, meson-built kernel code and
        // SQLite; 4 MiB keeps that native chain well clear of the guard page.
        worker.stackSize = 4 << 20
        worker.qualityOfService = .userInitiated
        lock.lock()
        thread = worker
        lock.unlock()
        log.info("[KernelBootThread] starting the dedicated boot thread")
        worker.start()
    }

    /// Record the outcome and answer everyone waiting, exactly once.
    private static func settle(_ result: KernelBootOutcome) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = result
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        log.info("[KernelBootThread] settled with \(pending.count) waiter(s)")
        for deliver in pending { deliver(result) }
    }
}
