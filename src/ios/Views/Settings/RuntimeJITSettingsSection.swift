//
//  RuntimeJITSettingsSection.swift
//  Minis - Settings
//
//  [T-runtime-jit-gating] Settings section for Runtime JIT: the status of the
//  existing "ARM64 translator" engine mode, the route it would use, the reason
//  when this device has none, and the one action that changes it.
//
//  [T-rootfs-ui-jit-card] Keep the visible controls compact: a toggle, a short
//  status value and always-visible explanatory / diagnostic footer copy.
//
//  This view is SELF-CONTAINED on purpose. It renders exactly one `Section`, so
//  the host settings page only has to place `RuntimeJITSettingsSection()` once
//  (see the note at the bottom of this file) — it does not need a row, a state
//  property or a probe of its own, and it can be dropped in or removed without
//  touching anything around it.
//
//  It introduces NO new preference. The switch it writes is
//  `agent.linux.acceleration.mode`, the key `ISHKernel.bootWithRootPath:` reads
//  to decide ISH_JIT and to install a JIT region. AOJIT (the AOT images linked
//  into the app, `aojitEnabled`) is a different mechanism with its own page and
//  is not touched from here.
//

import SwiftUI
import Foundation

struct RuntimeJITSettingsSection: View {
    /// The stored engine mode. Writing it here is the same write the Linux
    /// acceleration picker performs, which is why no second key is introduced.
    @AppStorage(LinuxAcceleration.modeKey) private var mode: String = LinuxAcceleration.optimized

    /// Probed device facts; nil until the first probe lands.
    @State private var facts: RuntimeJITCapability.Facts?
    /// [T-jit-probe-once] The stored mode `facts` was gathered for, so a plain
    /// re-appearance can skip the probe while a mode change still re-runs it.
    @State private var lastProbedMode: String?
    @State private var isProbing = true
    /// `JITSetupSheet`'s binding: whether a debugger is attached right now.
    @State private var debuggerAttached: Bool?
    /// Real mapped capacity/use parsed from libish, not the preference value.
    @State private var regionUsage: RuntimeJITCapability.RegionUsage?
    @State private var showSetup = false

    var body: some View {
        Section {
            Toggle(isOn: jitEnabledBinding) {
                Label(AppLocalized("Runtime JIT"),
                      systemImage: CompatSymbol.resolve("bolt.fill"))
            }

            HStack(alignment: .firstTextBaseline) {
                Text(AppLocalized("Status"))
                    .foregroundColor(.secondary)
                Spacer(minLength: 8)
                Text(statusSummary)
                    .foregroundColor(facts.map { statusColor(for: $0) } ?? .secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
            }
            .font(.footnote)

        } header: {
            // Kept: the header is what anchors this card when it is dropped
            // into the Tools list after "Linux Acceleration". It names the
            // group; the row label names the switch. Same key on purpose.
            Text(AppLocalized("Runtime JIT"))
                .textCase(nil)
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                Text(AppLocalized("Runtime JIT gives iSH’s ARM64 translator executable memory so it can translate Linux code as it runs."))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = statusDetail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if mode == LinuxAcceleration.jit {
                    if let usage = regionUsage {
                        Text(String(format: AppLocalized("Code region: %.1f of %d MB used"),
                                    usage.usedMB, usage.capacityMB))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if usage.isFull {
                            Text(AppLocalized("Full: only blocks compiled from now on fall back to the gadget engine; restart Minis to get a fresh region."))
                                .font(.caption2)
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(AppLocalized("The code region is reserved once per Minis launch and is never reclaimed or enlarged. A changed size applies after Minis restarts; live usage is available in Linux with `cat /proc/ish/jit`."))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(AppLocalized("For heavy Python, Node and package builds: 192 MB default, 256 MB maximum. Physical memory grows only as translated code is written."))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let facts {
                    let route = resolvedRoute.map { RuntimeJITCapability.title(for: $0) }
                        ?? AppLocalized("Unavailable")
                    let routeLabel = AppLocalized("Route")
                    let signatureLabel = AppLocalized("Signature")
                    let applicationMark = facts.platformApplication ? "✓" : "✗"
                    let sandboxMark = facts.noSandbox ? "✓" : "✗"
                    let diagnostic = routeLabel + ": " + route + " · " + signatureLabel
                        + ": platform-application " + applicationMark + " no-sandbox " + sandboxMark
                    Text(diagnostic)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // [T-aojit-independence] One short line, not the long comparison
                // this used to carry: the user asked for a plain explanation of
                // what JIT IS, and the old paragraph explained an internal
                // relationship instead. AOJIT still keeps its own switch, which
                // is the only fact a user needs from here.
                Text(AppLocalized("Runtime JIT is independent of AOJIT; AOJIT keeps its own switch."))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                // The debugger route is the only one Minis cannot confirm
                // ahead of time: whether StikDebug answers the handshake is
                // known at launch, not now. Say so instead of promising that
                // the next launch will definitely be faster.
                if let facts, case .pendingLaunch(.debugger) = RuntimeJITCapability.modeState(facts) {
                    Text(AppLocalized("If the debugger does not answer at launch, Minis keeps this setting but runs on the gadget engine."))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .compatTask {
            await probe()
        }
        .sheet(isPresented: $showSetup) {
            JITSetupSheet(attached: $debuggerAttached)
        }
    }

    /// Gathers the facts off the main thread: the self-map probe maps 1 MiB,
    /// flips it executable and CALLS into it, and the environment probe lists
    /// system directories. Neither belongs on a view update.
    private func probe() async {
        // [T-jit-probe-once] Re-probing is what a mode change needs (the badge
        // must follow the switch without leaving the page); appearing a second
        // time does not. Without this guard every re-entry — and every
        // re-created sheet — launched another detached probe that maps and
        // CALLS executable memory. `jitSelfMapAvailable()` itself is already
        // `dispatch_once` in ObjC (`ISHKernel.m:3271-3279`) and
        // `installJITRegionIfEnabled()` is guarded by `g_jit_region_claimed`
        // (`:3288`), so this was never the 675 MB culprit — but the probe also
        // re-reads the directory-listing device environment, which has no such
        // memo at the AVFoundation boundary. Skip the work when we already hold
        // a result for the current mode.
        if facts != nil, lastProbedMode == mode {
            // The expensive route/self-map probe stays memoised, but the live
            // region figures are cheap to refresh when the card reappears
            // after a heavy task.
            let report = await Task.detached(priority: .userInitiated) {
                ISHKernel.jitRuntimeStatusReport()
            }.value
            regionUsage = RuntimeJITCapability.RegionUsage.parse(report)
            isProbing = false
            return
        }
        isProbing = true
        let snapshot = await Task.detached(priority: .userInitiated) { () -> RuntimeJITProbeSnapshot in
            let env = DeviceEnvironmentInfo.shared
            return RuntimeJITProbeSnapshot(
                osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                selfMapAvailable: ISHKernel.jitSelfMapAvailable(),
                regionClaimed: ISHKernel.jitRegionClaimed(),
                debuggerAttached: ISHKernel.jitDebuggerAttached(),
                platformApplication: SigningEntitlements.platformApplication,
                noSandbox: SigningEntitlements.noSandbox,
                isTrollStore: env.isTrollStore,
                isJailbroken: env.isJailbroken,
                runtimeReport: ISHKernel.jitRuntimeStatusReport())
        }.value
        // StikDebug availability asks UIApplication whether the scheme is
        // registered, so it stays on the main actor.
        let servicer = JITBootstrap.isStikDebugInstalled
        debuggerAttached = snapshot.debuggerAttached
        facts = RuntimeJITCapability.Facts(
            osMajorVersion: snapshot.osMajor,
            isArm64: Self.isArm64,
            debuggerAttached: snapshot.debuggerAttached,
            trapServicerInstalled: servicer,
            selfMapAvailable: snapshot.selfMapAvailable,
            regionClaimed: snapshot.regionClaimed,
            platformApplication: snapshot.platformApplication,
            noSandbox: snapshot.noSandbox,
            isTrollStore: snapshot.isTrollStore,
            isJailbroken: snapshot.isJailbroken,
            mode: mode
        )
        regionUsage = RuntimeJITCapability.RegionUsage.parse(snapshot.runtimeReport)
        isProbing = false
        lastProbedMode = mode
    }

    private static var isArm64: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    /// Re-probe after the mode changes so the status row reflects the new
    /// choice without leaving the page.
    private func refresh() {
        Task { @MainActor in await probe() }
    }

    /// Turning it on writes the mode the kernel boots with, and — exactly like
    /// the existing attach flow — takes a region right away when a debugger is
    /// still attached, because StikDebug lets go a moment after it relaunches
    /// the app.
    private func enable() {
        mode = LinuxAcceleration.jit
        JITBootstrap.claimIfPossible()
        refresh()
    }

    /// Do not let a green switch claim success before the executable-memory
    /// probe proves a route exists. The existing setup sheet remains the path
    /// for unavailable installs; choosing Off is always immediate.
    private var jitEnabledBinding: Binding<Bool> {
        Binding(
            get: { mode == LinuxAcceleration.jit },
            set: { enabled in
                guard enabled else {
                    mode = LinuxAcceleration.optimized
                    refresh()
                    return
                }
                guard let facts,
                      RuntimeJITCapability.resolve(facts).isAvailable else {
                    showSetup = true
                    return
                }
                enable()
            })
    }

    // MARK: - Presentation helpers

    /// A compact status value stays beside the label; details live in footer.
    private var statusSummary: String {
        guard let facts else {
            return isProbing ? AppLocalized("Checking…") : AppLocalized("Status unavailable")
        }
        return RuntimeJITCapability.badge(for: RuntimeJITCapability.modeState(facts))
    }

    /// The full-width caption explaining the current state, or nil while the
    /// first probe is still running.
    private var statusDetail: String? {
        guard let facts else {
            return isProbing
                ? nil
                : AppLocalized("Checks whether this install can run JIT-compiled code at all, and says why when it cannot.")
        }
        switch RuntimeJITCapability.modeState(facts) {
        case .active:
            return AppLocalized("This process already holds an executable region, so guest code started now runs on the ARM64 translator.")
        case .pendingLaunch:
            return AppLocalized("The mode is stored. Stored regions are claimed at launch, so quit and reopen Minis for it to take effect.")
        case .requestedUnavailable(let block):
            return RuntimeJITCapability.reason(for: block, facts: facts)
        case .off:
            return AppLocalized("Off. Guest code runs on the gadget dispatcher — slower, but it needs no executable memory and no debugger.")
        }
    }

    /// The route this process uses, or would use once the mode is read at
    /// boot. Nil while the mode is off on a device with no route at all.
    private var resolvedRoute: RuntimeJITCapability.Route? {
        guard let facts else { return nil }
        switch RuntimeJITCapability.modeState(facts) {
        case .active(let route), .pendingLaunch(let route):
            return route
        case .requestedUnavailable:
            return nil
        case .off:
            return RuntimeJITCapability.resolve(facts).route
        }
    }

    private func statusColor(for facts: RuntimeJITCapability.Facts) -> Color {
        switch RuntimeJITCapability.modeState(facts) {
        case .active: return .green
        case .pendingLaunch: return .orange
        // Chosen but unobtainable in this process: worth attention, not the
        // red reserved for something that just failed or destroys data.
        case .requestedUnavailable: return .orange
        case .off: return .secondary
        }
    }

}

/// What one probe pass collects, gathered off the main thread.
///
/// File scope, not nested in the view: a nested type inside a `@MainActor` view
/// would be built from the detached task, and the isolation story is clearer
/// (and cannot silently become main-actor-only) when the snapshot is a plain
/// top-level `Sendable` value.
private struct RuntimeJITProbeSnapshot: Sendable {
    let osMajor: Int
    let selfMapAvailable: Bool
    let regionClaimed: Bool
    let debuggerAttached: Bool
    let platformApplication: Bool
    let noSandbox: Bool
    let isTrollStore: Bool
    let isJailbroken: Bool
    let runtimeReport: String
}

// MARK: - Where this section is used
//
// Inserted exactly once, in `ToolsSettingsView.body` directly after the
// "Linux Acceleration" section:
//
//     RuntimeJITSettingsSection()
//
// That single call is the whole integration: the section renders its own
// Section, reads and writes `LinuxAcceleration.modeKey` and probes on appear,
// so the host page needs no state, no probe and no other change. Being
// self-contained is deliberate — several sessions edit settings sources at
// once, and a view that only adds one line cannot collide with them.
