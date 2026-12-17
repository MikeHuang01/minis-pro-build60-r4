//
//  RuntimeJITSettingsSection.swift
//  Minis - Settings
//
//  [T-runtime-jit-gating] Settings section for Runtime JIT: the status of the
//  existing "ARM64 translator" engine mode, the route it would use, the reason
//  when this device has none, and the one action that changes it.
//
//  [T-rootfs-ui-jit-card] Layout, second device pass:
//
//  The first version put the whole status SENTENCE in the trailing column of
//  the title row:
//
//      HStack { Text("JIT"); Spacer(); Text(statusTitle) }
//
//  On a phone that column is ~40% of the row, so "On — the ARM64 translator
//  runs guest code" wrapped into four short lines of green text squeezed next
//  to the title, the signature diagnostics were pushed to the right edge the
//  same way, and "Stop Using Runtime JIT" was painted full-row red even though
//  turning JIT off destroys nothing. What the card shows now, in order:
//
//    1. a compact title row: name + one SHORT state badge (On / Next launch /
//       Unavailable / Off) — never a sentence there;
//    2. the state explanation as its own full-width, left-aligned, secondary
//       line, so it wraps like normal prose under the title;
//    3. route and signature as left-aligned label / value pairs (a diagnostic,
//       not a right-aligned value column);
//    4. one neutral action row, in the normal accent colour and one step down
//       in weight, because none of the three actions deletes anything.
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

struct RuntimeJITSettingsSection: View {
    /// The stored engine mode. Writing it here is the same write the Linux
    /// acceleration picker performs, which is why no second key is introduced.
    @AppStorage(LinuxAcceleration.modeKey) private var mode: String = LinuxAcceleration.optimized

    /// Probed device facts; nil until the first probe lands.
    @State private var facts: RuntimeJITCapability.Facts?
    @State private var isProbing = true
    /// `JITSetupSheet`'s binding: whether a debugger is attached right now.
    @State private var debuggerAttached: Bool?
    @State private var showSetup = false

    var body: some View {
        Section {
            // One card row: title + badge on a single compact line, then the
            // explanation and the facts underneath it, all left aligned.
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // [T-runtime-jit-short-title] The card is titled with the
                    // acronym alone ("JIT"): "Runtime JIT" was the same name
                    // twice next to a page already called JIT, and the long
                    // title competed with the status badge on a phone. The key
                    // ("Runtime JIT") is unchanged and shared with the section
                    // header below, so both pages that host this section — the
                    // Rootfs page and Settings › Tools — move together.
                    Text(AppLocalized("Runtime JIT"))
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    statusBadge
                }

                if let detail = statusDetail {
                    Text(detail)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isProbing && facts == nil {
                    HStack(spacing: 6) {
                        ProgressView().compatControlSize(.mini)
                        Text(AppLocalized("Checking this device…"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                if facts != nil, let route = resolvedRoute {
                    factRow(AppLocalized("Route"), RuntimeJITCapability.title(for: route))
                }

                // Signature facts stay visible, but labelled for what they
                // are: a diagnostic. A platform-application signature alone has
                // never been enough to execute memory on iOS 26+, and this row
                // must not imply otherwise. Left aligned with the rest of the
                // card, not pushed to the trailing edge.
                if let facts {
                    factRow(AppLocalized("Signature"),
                            "platform-application \(facts.platformApplication ? "✓" : "✗")  ·  no-sandbox \(facts.noSandbox ? "✓" : "✗")",
                            monospaced: true)
                }
            }

            // The action offered is the honest one for the current state:
            // change the mode when a route exists, explain (and offer the attach
            // flow) when it does not.
            actionButton
        } header: {
            Text(AppLocalized("Runtime JIT"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                // The debugger route is the only one Minis cannot confirm
                // ahead of time: whether StikDebug answers the handshake is
                // known at launch, not now. Say so instead of promising that
                // the next launch will definitely be faster.
                if let facts, case .pendingLaunch(.debugger) = RuntimeJITCapability.modeState(facts) {
                    Text(AppLocalized("If the debugger does not answer at launch, Minis keeps this setting but runs on the gadget engine."))
                }
                Text(AppLocalized("Runtime JIT is independent of AOJIT: AOJIT runs the AOT images linked into the app, runtime JIT hands the emulator executable memory for blocks it compiles as it runs. AOJIT keeps its own switch."))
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
                isJailbroken: env.isJailbroken)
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
        isProbing = false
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

    // MARK: - Presentation helpers

    /// The short badge that sits on the title row. Deliberately one or two
    /// words: the sentence that explains the state lives on its own line below.
    @ViewBuilder
    private var statusBadge: some View {
        if let facts {
            let color = statusColor(for: facts)
            Text(RuntimeJITCapability.badge(for: RuntimeJITCapability.modeState(facts)))
                .font(.caption2.weight(.semibold))
                .foregroundColor(color)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .compatBackground(color.opacity(0.15), in: Capsule())
        } else if isProbing {
            ProgressView().compatControlSize(.mini)
        } else {
            Text(verbatim: "—")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    /// The full-width explanation of what the badge means right now, or nil
    /// while the first probe is still running (the spinner says that).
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

    @ViewBuilder
    private var actionButton: some View {
        if let facts {
            let capability = RuntimeJITCapability.resolve(facts)
            if facts.requestsJIT {
                // Turning JIT off deletes no data: it is a preference change, so
                // it keeps the normal accent colour and the row's usual weight
                // instead of a full-width red row.
                Button {
                    mode = LinuxAcceleration.optimized
                    refresh()
                } label: {
                    Label(LKey("Stop Using Runtime JIT"), systemImage: CompatSymbol.resolve("bolt.slash"))
                        .font(.subheadline)
                }
            } else if capability.isAvailable {
                Button {
                    enable()
                } label: {
                    Label(LKey("Use Runtime JIT"), systemImage: CompatSymbol.resolve("bolt.fill"))
                        .font(.subheadline)
                }
            } else {
                Button {
                    showSetup = true
                } label: {
                    Label(LKey("Set Up JIT…"), systemImage: CompatSymbol.resolve("wrench.and.screwdriver"))
                        .font(.subheadline)
                }
            }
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

    /// Label above value, both left aligned: the same shape the rest of the
    /// app's diagnostic rows use, so nothing has to be read across the row.
    private func factRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
            Group {
                if monospaced {
                    Text(value).font(.system(.caption2, design: .monospaced))
                } else {
                    Text(value).font(.caption)
                }
            }
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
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
