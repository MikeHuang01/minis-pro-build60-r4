#!/usr/bin/env swift
// [T-ios-composer-telemetry] The composer's dashboard strip shows three
// figures for the CURRENT session: cumulative tokens, the provider-reported
// cache hit, and how much of the context window is in use.
//
// The risky parts are not the arithmetic but the honesty rules around it:
//
//   [1] a reading belongs to exactly one session (no session → no reading),
//   [2] missing usage stays missing (no context report → no "0%"; an all-zero
//       session → no strip at all, instead of a row of zeroes),
//   [3] the cache-hit definition is the provider's (cache read over billed
//       input), not an estimate,
//   [4] the strip reads session-scoped state only, is rebuilt per session and
//       is quiet while a session is still loading.
//
// Run: swift SessionTelemetryTests.swift
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
var failures = 0
func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}

// MARK: - [1-3] The maths, mirrored from SessionTelemetry

struct Reading {
    let sessionId: String
    let input: Int
    let output: Int
    let cacheRead: Int
    let cacheWrite: Int
    let used: Int
    let window: Int

    var total: Int { input + output + cacheRead + cacheWrite }
    var billableInput: Int { input + cacheRead + cacheWrite }
    var cacheHitPercent: Double? {
        guard cacheRead > 0, billableInput > 0 else { return nil }
        return Double(cacheRead) / Double(billableInput) * 100
    }
    var hasContext: Bool { used > 0 && window > 0 }
    var percent: Int? {
        guard hasContext else { return nil }
        return min(100, max(0, Int((Double(used) / Double(window) * 100).rounded())))
    }
    var isEmpty: Bool { total == 0 && !hasContext }
}

func make(_ sessionId: String?, input: Int, output: Int, cacheRead: Int, cacheWrite: Int,
          used: Int, window: Int) -> Reading? {
    guard let sessionId, !sessionId.isEmpty else { return nil }
    let reading = Reading(sessionId: sessionId,
                          input: max(0, input), output: max(0, output),
                          cacheRead: max(0, cacheRead), cacheWrite: max(0, cacheWrite),
                          used: used, window: window)
    return reading.isEmpty ? nil : reading
}

func compact(_ value: Int) -> String {
    if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
    if value >= 1_000 { return String(format: "%.1fK", Double(value) / 1_000) }
    return "\(value)"
}

// No session, no reading — a draft chat must not borrow the previous figures.
check("no session → no strip", make(nil, input: 10, output: 20, cacheRead: 30, cacheWrite: 0, used: 100, window: 1000) == nil)
check("empty session id → no strip", make("", input: 10, output: 20, cacheRead: 30, cacheWrite: 0, used: 100, window: 1000) == nil)

// Nothing reported yet: no fabricated zeroes.
check("all-zero usage → no strip", make("s1", input: 0, output: 0, cacheRead: 0, cacheWrite: 0, used: 0, window: 0) == nil)

let mixed = make("s1", input: 1_000, output: 500, cacheRead: 3_000, cacheWrite: 500, used: 20_000, window: 200_000)
check("total counts output and cache too", mixed?.total == 5_000)
check("billed input includes cache read and write", mixed?.billableInput == 4_500)
check("cache hit = cacheRead / billed input", abs((mixed?.cacheHitPercent ?? 0) - 3000.0 / 4500.0 * 100) < 0.0001)
check("context percent = used / window", mixed?.percent == 10)
check("reading keeps its own session id", mixed?.sessionId == "s1")

// Cache hit is a provider figure: nothing read from cache means "unknown", not 0%.
let noCache = make("s1", input: 1_000, output: 100, cacheRead: 0, cacheWrite: 0, used: 1_000, window: 100_000)
check("no cache read → no cache segment", noCache?.cacheHitPercent == nil)
check("cache write alone is not a hit", make("s1", input: 10, output: 10, cacheRead: 0, cacheWrite: 900, used: 0, window: 0)?.cacheHitPercent == nil)

// Context needs BOTH sides. A model without a known window must not print a %.
check("missing window → no context segment",
      make("s1", input: 100, output: 100, cacheRead: 0, cacheWrite: 0, used: 100, window: 0)?.percent == nil)
check("missing used figure → no context segment",
      make("s1", input: 100, output: 100, cacheRead: 0, cacheWrite: 0, used: 0, window: 100_000)?.percent == nil)
check("a token-only session still renders (context segment simply absent)",
      make("s1", input: 100, output: 100, cacheRead: 0, cacheWrite: 0, used: 0, window: 0)?.percent == nil)

// Clamping and rounding.
check("over-window is clamped to 100%",
      make("s1", input: 1, output: 1, cacheRead: 0, cacheWrite: 0, used: 250_000, window: 200_000)?.percent == 100)
check("percent rounds to nearest", make("s1", input: 1, output: 1, cacheRead: 0, cacheWrite: 0, used: 1, window: 3)?.percent == 33)
check("full window is 100%", make("s1", input: 1, output: 1, cacheRead: 0, cacheWrite: 0, used: 100, window: 100)?.percent == 100)

// Corrupt reload guard: negative counters contribute nothing.
let negative = make("s1", input: -500, output: 100, cacheRead: 0, cacheWrite: 0, used: 0, window: 0)
check("negative counters are clamped", negative?.total == 100)

// Switching sessions replaces the figures rather than adding to them.
let first = make("s1", input: 10, output: 20, cacheRead: 0, cacheWrite: 0, used: 0, window: 0)
let second = make("s2", input: 1, output: 2, cacheRead: 0, cacheWrite: 0, used: 0, window: 0)
check("each session has its own reading", first?.sessionId == "s1" && second?.sessionId == "s2" && first?.total != second?.total)

// Formatting matches the usage sheet's compaction.
check("compaction 999", compact(999) == "999")
check("compaction 1000", compact(1_000) == "1.0K")
check("compaction 12_345", compact(12_345) == "12.3K")
check("compaction 1_234_567", compact(1_234_567) == "1.2M")

// MARK: - [4] Wiring: session-scoped, rebuilt per session, quiet while loading

let model = source("Views/Chat/AIChatView/Support/SessionTelemetry.swift")
let bar = source("Views/Chat/AIChatView/Composer/SessionTelemetryBar.swift")
let inputBar = source("Views/Chat/AIChatView/AIChatView+InputBar.swift")

check("the model refuses to build without a session id",
      model.contains("guard let sessionId, !sessionId.isEmpty else { return nil }"))
check("an all-zero reading is dropped, not rendered",
      model.contains("return reading.isEmpty ? nil : reading"))
check("context requires both sides",
      model.contains("context: (usedContext > 0 && window > 0)"))
check("cache hit is cacheRead over billed input",
      model.contains("guard cacheReadTokens > 0, billableInputTokens > 0 else { return nil }")
      && model.contains("billableInputTokens: Int { inputTokens + cacheReadTokens + cacheWriteTokens }"))
check("the model holds no state and no persistence",
      !model.contains("UserDefaults") && !model.contains("static var cached") && !model.contains("@Published"))
check("the cache-hit definition is documented as provider-reported",
      model.contains("provider's own `usage`"))

check("the strip is rendered only when a reading exists",
      inputBar.contains("if let telemetry = sessionTelemetry {"))
check("the strip is rebuilt per session instead of animating across sessions",
      inputBar.contains(".id(telemetry.sessionId)"))
check("the reading comes from the session's own counters",
      inputBar.contains("vm.sessionInputTokens")
      && inputBar.contains("vm.sessionOutputTokens")
      && inputBar.contains("vm.sessionCacheReadTokens")
      && inputBar.contains("vm.sessionCacheWriteTokens"))
check("the context figure is the published outbound usage",
      inputBar.contains("let usage = vm.contextUsage")
      && inputBar.contains("usedContext: usage?.usedTokens ?? 0")
      && inputBar.contains("window: usage?.windowTokens ?? 0"))
check("the strip is quiet while a session is still loading",
      inputBar.contains("guard !vm.isLoadingSession else { return nil }"))
check("tapping the strip opens the existing usage sheet",
      inputBar.contains("onOpenDetails: { showTokenUsage = true }")
      && source("Views/Chat/AIChatView/AIChatView.swift").contains("TokenUsageSheet(vm: cached.vm)"))
check("the strip cannot fabricate a percentage of its own",
      !bar.contains("usedTokens: 0") && bar.contains("telemetry.context"))
check("the strip carries one VoiceOver sentence, not loose fragments",
      bar.contains(".accessibilityElement(children: .ignore)")
      && bar.contains(".accessibilityValue(Text(verbatim: spokenValue))"))
check("session counters are zeroed before a reload rebuilds them",
      source("Agent/Chat/AIChatViewModel+Persistence.swift").contains("sessionInputTokens = 0")
      && source("Agent/Chat/AIChatViewModel+Persistence.swift").contains("sessionCacheWriteTokens = 0"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
