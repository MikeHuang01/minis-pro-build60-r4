#!/usr/bin/env swift
// [T-runtime-jit-gating] Runtime JIT must be reachable and honest, without
// becoming a SECOND switch that disagrees with the engine.
//
// The engine side already exists, so this test pins three things instead of
// two booleans:
//
//   [1] the rules — which device facts yield which route, including the two
//       refusals that protect the process (a debugger that answers no trap, and
//       iOS 26+'s TXM), and the rule that a platform-application signature
//       alone never grants JIT;
//   [2] the wiring — the Settings section writes the SAME key the kernel reads
//       at boot, and nothing anywhere gains an `aojitEnabled` write, so runtime
//       JIT stays independent of AOJIT; two pages host that one section (the
//       Rootfs page, where the VM lives, and Settings › Tools), and neither of
//       them adds a second copy of the state;
//   [3] the build facts behind the reasons — the TrollStore entitlements do
//       carry dynamic-codesigning, while the iOS 15+ TIPA signature strips it,
//       which is exactly why "iOS 26+ needs a debugger" is a true statement and
//       "platform binary, therefore JIT" is not.
//
// Run: swift RuntimeJITCapabilityTests.swift
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let repo = root.deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
func repoSource(_ path: String) -> String {
    (try? String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
/// Index of `needle` in `haystack`, or the end — a missing anchor must fail the
/// assertion it feeds, never crash the run.
func idx(_ haystack: String, _ needle: String) -> String.Index {
    haystack.range(of: needle)?.lowerBound ?? haystack.endIndex
}
var failures = 0
func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}
func between(_ text: String, _ start: String, _ end: String) -> String {
    guard let s = text.range(of: start), let e = text.range(of: end, range: s.upperBound..<text.endIndex) else {
        return ""
    }
    return String(text[s.upperBound..<e.lowerBound])
}
/// Strips `//` comment lines so "this file says nothing about AOJIT" means
/// exactly that in CODE — the header comments deliberately name AOJIT and
/// jit_control to explain why they are unrelated.
func code(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
}

// MARK: - [1] Rules (mirrored from RuntimeJITCapability.resolve)

struct Facts {
    var osMajorVersion = 14
    var isArm64 = true
    var debuggerAttached = false
    var trapServicerInstalled = false
    var selfMapAvailable = false
    var regionClaimed = false
    var platformApplication = false
    var noSandbox = false
    var isTrollStore = false
    var isJailbroken = false
    var mode = "optimized"

    var enforcesTXM: Bool { osMajorVersion >= 26 }
    var requestsJIT: Bool { mode == "jit" }
}

enum Route: String { case selfMap, debugger }

/// Same order as the production resolver: arm64, self-map, debugger, and then
/// the refusals.
func resolve(_ f: Facts) -> (route: Route?, block: String?) {
    guard f.isArm64 else { return (nil, "unsupportedBuild") }
    if !f.enforcesTXM, f.selfMapAvailable { return (.selfMap, nil) }
    if f.debuggerAttached, f.trapServicerInstalled { return (.debugger, nil) }
    if f.debuggerAttached { return (nil, "debuggerWithoutTrapServicer") }
    if f.enforcesTXM { return (nil, "needsDebugger") }
    return (nil, "selfMapProbeFailed")
}

func resolveModeState(_ f: Facts) -> (String, String?) {
    let r = resolve(f)
    guard f.requestsJIT else { return ("off", nil) }
    guard r.route != nil else { return ("requestedUnavailable", r.block) }
    return f.regionClaimed ? ("active", nil) : ("pendingLaunch", nil)
}

// A pre-TXM TrollStore/self-mapped install needs nothing else.
check("iOS 15 self-mapped region → route", resolve(Facts(osMajorVersion: 15, selfMapAvailable: true)).route == .selfMap)
check("iOS 15 self-map route reports no blocker", resolve(Facts(osMajorVersion: 15, selfMapAvailable: true)).block == nil)
check("iOS 18 self-mapped region → route", resolve(Facts(osMajorVersion: 18, selfMapAvailable: true)).route == .selfMap)

// iOS 26+ : a debugger is the only route, and only if something answers it.
check("iOS 26 debugger + StikDebug → route",
      resolve(Facts(osMajorVersion: 26, debuggerAttached: true, trapServicerInstalled: true)).route == .debugger)
check("iOS 26 debugger without a trap servicer is refused, not attempted",
      resolve(Facts(osMajorVersion: 26, debuggerAttached: true)).block == "debuggerWithoutTrapServicer")
check("iOS 26 with nothing attached → needsDebugger",
      resolve(Facts(osMajorVersion: 26)).block == "needsDebugger")
check("iOS 26 ignores a self-map claim — TXM is authoritative",
      resolve(Facts(osMajorVersion: 26, selfMapAvailable: true)).block == "needsDebugger")

// Pre-TXM, probe failed: no route, and no debugger fallback by assumption.
check("iOS 15 self-map probe failure blocks", resolve(Facts(osMajorVersion: 15)).block == "selfMapProbeFailed")

// THE safety rule: the signature is a diagnostic, never a permission.
var signatureOnly = Facts(osMajorVersion: 15)
signatureOnly.platformApplication = true
signatureOnly.noSandbox = true
signatureOnly.isTrollStore = true
check("platform-application + no-sandbox alone never grants JIT", resolve(signatureOnly).route == nil)
var signatureOnly26 = signatureOnly
signatureOnly26.osMajorVersion = 26
check("platform-application alone never grants JIT on iOS 26 either",
      resolve(signatureOnly26).route == nil && resolve(signatureOnly26).block == "needsDebugger")

// Debugger-without-servicer outranks the TXM message: the user's next action
// (install StikDebug) differs, and the kernel refuses before issuing a trap.
check("debugger-without-servicer is reported before the generic TXM reason",
      resolve(Facts(osMajorVersion: 27, debuggerAttached: true)).block == "debuggerWithoutTrapServicer")

// Non-arm64 builds have no translator at all.
check("non-arm64 build is unsupported", resolve(Facts(osMajorVersion: 15, isArm64: false, selfMapAvailable: true)).block == "unsupportedBuild")

// Mode state: chosen vs in effect vs off (the kernel only reads the mode at boot).
check("mode off", resolveModeState(Facts(mode: "optimized")).0 == "off")
check("mode jit + route + claimed → active", resolveModeState(Facts(osMajorVersion: 15, selfMapAvailable: true, regionClaimed: true, mode: "jit")).0 == "active")
check("mode jit + route + not yet booted → pending launch",
      resolveModeState(Facts(osMajorVersion: 15, selfMapAvailable: true, mode: "jit")).0 == "pendingLaunch")
check("mode jit + no route → requested but unavailable",
      resolveModeState(Facts(osMajorVersion: 26, mode: "jit")).0 == "requestedUnavailable")

// MARK: - [2] Wiring: one switch, and it is not AOJIT's

let kernel = source("iSH/ISHKernel.m")
let section = source("Views/Settings/RuntimeJITSettingsSection.swift")
let capability = source("Views/Settings/RuntimeJITCapability.swift")
let settingsTools = source("Views/Settings/ToolsSettingsView.swift")
let rootfsPage = source("Views/Rootfs/RootfsManagementView.swift")
let entitlements = source("Minis-TrollStore.entitlements")
let workflow = repoSource(".github/workflows/build-r4.yml")
let project = source("Minis.xcodeproj/project.pbxproj")

check("kernel boots the engine from the existing acceleration mode key",
      kernel.contains("stringForKey:@\"agent.linux.acceleration.mode\"")
      && kernel.contains("setenv(\"ISH_JIT\", jitPref ? \"1\" : \"0\", 1)"))
check("installer prefers self-mapping, then the debugger",
      idx(kernel, "ish_os_enforces_txm() && [self jitSelfMapAvailable]")
      < idx(kernel, "ish_ios_install_jit_region((size_t)mb << 20, &reason)")
      && kernel.contains("ish_os_enforces_txm() && [self jitSelfMapAvailable]"))
check("installer refuses to trap without CS_DEBUGGED",
      kernel.contains("if (!ish_cs_debugged()) {")
      && kernel.contains("no debugger attached (CS_DEBUGGED clear)"))
check("installer refuses to trap without a servicer",
      kernel.contains("if (!atomic_load(&g_jit_trap_servicer_expected)) {")
      && kernel.contains("nothing will answer JIT traps"))
check("the section writes the same key the kernel reads",
      section.contains("@AppStorage(LinuxAcceleration.modeKey) private var mode")
      && section.contains("mode = LinuxAcceleration.jit")
      && section.contains("mode = LinuxAcceleration.optimized"))
check("the capability model does not duplicate the key literal",
      !capability.contains("\"agent.linux.acceleration.mode\"")
      && capability.contains("LinuxAcceleration.jit"))
check("runtime JIT never writes the AOJIT key",
      !code(section).contains("aojitEnabled") && !code(capability).contains("aojitEnabled"))
check("runtime JIT does not drive AOJIT's jit_control",
      !code(section).contains("jit_control") && !code(capability).contains("jit_control"))
check("the old acceleration page keeps its own switch reachable",
      settingsTools.contains("Text(AppLocalized(\"JIT Kernel\")).tag(LinuxAcceleration.jit)"))
check("the resolver never consults the signature",
      !between(capability, "static func resolve(_ facts: Facts)", "// MARK: - Presentation")
        .contains("platformApplication"))
check("the reason text is where the signature is mentioned",
      capability.contains("if facts.isTrollStore || facts.isJailbroken || (facts.platformApplication && facts.noSandbox)"))
check("the section explains its independence from AOJIT in the UI",
      section.contains("Runtime JIT is independent of AOJIT"))
check("runtime JIT is reachable from Settings › Tools, exactly once",
      settingsTools.components(separatedBy: "RuntimeJITSettingsSection()").count - 1 == 1
      && settingsTools.contains("Text(AppLocalized(\"Linux Acceleration\"))\n            } footer: {\n                Text(accelFooter)\n            }"))
check("the section reuses the existing attach sheet instead of a second flow",
      section.contains("JITSetupSheet(attached: $debuggerAttached)"))
check("the section does not claim platform-application is sufficient",
      section.contains("Signature") && section.contains("platform-application \\(facts.platformApplication ? \"✓\" : \"✗\")"))
check("the section renders a single self-contained Section",
      section.contains("var body: some View {\n        Section {")
      && section.contains("} header: {")
      && section.contains("} footer: {"))
check("a debugger route is not promised before the launch proves it",
      section.contains("case .pendingLaunch(.debugger) = RuntimeJITCapability.modeState(facts)")
      && section.contains("If the debugger does not answer at launch"))
check("both new files are registered in the Xcode project",
      // Four entries each (PBXBuildFile, PBXFileReference, group child,
      // Sources phase); the build-file line names the file twice.
      project.components(separatedBy: "RuntimeJITCapability.swift").count - 1 == 6
      && project.components(separatedBy: "RuntimeJITSettingsSection.swift").count - 1 == 6)

// MARK: - [2b] Two entry points, one stored mode

check("the Rootfs page hosts the very same section, where the VM is managed",
      rootfsPage.components(separatedBy: "RuntimeJITSettingsSection()").count - 1 == 1)
check("the Rootfs entry is gated like AOJIT's and owns no state of its own",
      rootfsPage.contains("if viewModel.isInstalled {\n                RuntimeJITSettingsSection()\n            }")
      && !rootfsPage.contains("LinuxAcceleration")
      && !rootfsPage.contains("agent.linux.acceleration.mode"))
check("both entry points render the same parameterless section, never a second switch",
      settingsTools.components(separatedBy: "RuntimeJITSettingsSection()").count - 1 == 1
      && !rootfsPage.contains("RuntimeJITSettingsSection(mode:")
      && !settingsTools.contains("RuntimeJITSettingsSection(mode:")
      && section.components(separatedBy: "@AppStorage(LinuxAcceleration.modeKey)").count - 1 == 1)
check("every writer of the mode reads the same key, so the pages cannot disagree",
      // The raw literal lives in exactly one place — LinuxAcceleration.modeKey —
      // and both switches (the Rootfs page's section and Tools' picker) reach it
      // through that constant. A literal anywhere else would be a second key.
      settingsTools.contains("static let modeKey = \"agent.linux.acceleration.mode\"")
      && settingsTools.components(separatedBy: "\"agent.linux.acceleration.mode\"").count - 1 == 1
      && section.contains("@AppStorage(LinuxAcceleration.modeKey) private var mode: String = LinuxAcceleration.optimized")
      && settingsTools.contains("@AppStorage(LinuxAcceleration.modeKey) private var accelMode: String = LinuxAcceleration.optimized")
      && !section.contains("\"agent.linux.acceleration.mode\"")
      && !rootfsPage.contains("LinuxAcceleration"))

// MARK: - [2c] Compact card layout ([T-rootfs-ui-jit-card])
//
// A device screenshot showed the opposite of what these five checks pin: the
// status SENTENCE sat in the title row's trailing column, so on a phone it
// wrapped into a stack of short green lines beside the title; the signature
// diagnostics were pushed to the right edge the same way; and "Stop Using
// Runtime JIT" was a full-width red row even though turning JIT off destroys
// nothing. Short badge on the title row, explanation on its own left-aligned
// line, neutral action.

let titleRow = between(section, "HStack(alignment: .firstTextBaseline, spacing: 8) {", "Spacer(minLength: 8)")
let detailLine = between(section, "private var statusDetail: String?", "/// The route this process uses")
let factRowBody = between(section, "private func factRow(", "/// What one probe pass collects")

check("the title row carries a short badge, never the status sentence",
      section.contains("RuntimeJITCapability.badge(for: RuntimeJITCapability.modeState(facts))")
      && !code(section).contains("Text(statusTitle)")
      && !titleRow.isEmpty && !titleRow.contains("modeState") && !titleRow.contains("title(for:"))
check("the state explanation is its own full-width, left-aligned line",
      !detailLine.isEmpty && !detailLine.contains("Spacer")
      && section.contains(".fixedSize(horizontal: false, vertical: true)"))
check("route and signature are left-aligned label/value pairs",
      !factRowBody.isEmpty && !factRowBody.contains("Spacer(") && !factRowBody.contains("HStack"))
check("every badge is one or two words, not a sentence",
      capability.contains("static func badge(for mode: ModeState) -> String")
      && between(capability, "static func badge(for mode: ModeState) -> String", "static func title(for route: Route)")
            .components(separatedBy: "AppLocalized(\"").count - 1 == 4)
check("stopping runtime JIT is a neutral action, not a red full row",
      !section.contains(".foregroundColor(.red)")
      && section.contains("Label(LKey(\"Stop Using Runtime JIT\"), systemImage: CompatSymbol.resolve(\"bolt.slash\"))"))

// MARK: - [2d] The visible title is the acronym
//
// A device pass showed "Runtime JIT" spending the title row on a name the page
// already has, squeezing the status badge on a phone. The rename is a TEXT
// change only: the key stays "Runtime JIT" (so both hosts — Rootfs and Tools —
// keep rendering the same section) and no capability logic moves.
let catalogData = try? Data(contentsOf: root.appendingPathComponent("Localizable.xcstrings"))
let catalog = (try? JSONSerialization.jsonObject(with: catalogData ?? Data())) as? [String: Any] ?? [:]
func localized(_ key: String, _ language: String) -> String? {
    guard let strings = catalog["strings"] as? [String: Any],
          let entry = strings[key] as? [String: Any],
          let localizations = entry["localizations"] as? [String: Any],
          let row = localizations[language] as? [String: Any],
          let unit = row["stringUnit"] as? [String: String],
          unit["state"] == "translated" else { return nil }
    return unit["value"]
}
check("the card's visible title is JIT in every shipped language",
      localized("Runtime JIT", "en") == "JIT"
      && localized("Runtime JIT", "zh-Hans") == "JIT"
      && localized("Runtime JIT", "zh-Hant") == "JIT")
check("card row and section header still share that one key",
      section.components(separatedBy: "AppLocalized(\"Runtime JIT\")").count - 1 == 2)
check("no second title key was invented in code",
      !section.contains("AppLocalized(\"JIT\")") && !section.contains("LKey(\"JIT\")"))
check("the rename is text only: the capability wiring is untouched",
      section.contains("RuntimeJITCapability.modeState(facts)")
      && section.contains("@AppStorage(LinuxAcceleration.modeKey) private var mode"))

// MARK: - [3] Build facts behind the reasons
check("TrollStore entitlements carry the executable-memory keys",
      entitlements.contains("<key>dynamic-codesigning</key>")
      && entitlements.contains("<key>get-task-allow</key>")
      && entitlements.contains("<key>platform-application</key>"))
check("the iOS 15+ signature strips dynamic-codesigning / allow-jit",
      workflow.contains("for k in com.apple.security.cs.allow-jit com.apple.security.cs.allow-unsigned-executable-memory dynamic-codesigning; do")
      && workflow.contains("for banned in dynamic-codesigning com.apple.private.cs.debugger com.apple.private.skip-library-validation; do"))
check("the TIPA path is pinned to the proven r2 entitlement set",
      workflow.contains("entitlements match the proven r2 release set exactly"))
check("iOS 26+ TXM threshold in the capability model matches the kernel's",
      capability.contains("var enforcesTXM: Bool { osMajorVersion >= 26 }")
      && kernel.contains("majorVersion >= 26"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
