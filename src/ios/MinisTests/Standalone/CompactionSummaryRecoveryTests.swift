#!/usr/bin/env swift
// Standalone source-linked guards for compaction stream recovery. The app is
// not importable from a bare Swift script, so the pure retry policy is ported
// verbatim and compared against production, as in CompactionDecisionTests.
import Foundation

let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let production = (try? String(contentsOf: iosRoot.appendingPathComponent("Agent/Chat/AIChatViewModel+Compaction.swift"), encoding: .utf8)) ?? ""
var failures = 0
func check(_ name: String, _ condition: @autoclosure () -> Bool) {
    let passed = condition()
    print(passed ? "  ✅ \(name)" : "  ❌ \(name)")
    if !passed { failures += 1 }
}
func normalized(_ text: String) -> String {
    text.split(separator: "\n").map { line in
        guard let comment = line.range(of: "//") else { return String(line) }
        return String(line[..<comment.lowerBound])
    }.joined().filter { !$0.isWhitespace }
}
func functionBody(_ name: String, in text: String) -> String? {
    guard let start = text.range(of: "func \(name)(") else { return nil }
    var depth = 0, opened = false, output = ""
    var index = start.lowerBound
    while index < text.endIndex {
        let char = text[index]
        output.append(char)
        if char == "{" { depth += 1; opened = true }
        if char == "}" { depth -= 1; if opened && depth == 0 { break } }
        index = text.index(after: index)
    }
    return opened ? output : nil
}

enum Port {
    static let compactSummaryRetryLimit = 1
    static let compactSummaryRetryBackoffNanoseconds: UInt64 = 2_000_000_000
    static func compactSummaryRetryDelay(attempt: Int, hasPartialOutput: Bool, isCancelled: Bool) -> UInt64? {
        guard attempt < compactSummaryRetryLimit, !hasPartialOutput, !isCancelled else { return nil }
        return compactSummaryRetryBackoffNanoseconds
    }
}

print("▶ testRetryPolicyIsVerbatimAndBounded")
let productionPolicy = functionBody("compactSummaryRetryDelay", in: production) ?? ""
// Bind the verbatim policy below so this test remains a true source check.
let portSource = """
func compactSummaryRetryDelay(attempt: Int, hasPartialOutput: Bool, isCancelled: Bool) -> UInt64? {
    guard attempt < compactSummaryRetryLimit, !hasPartialOutput, !isCancelled else { return nil }
    return compactSummaryRetryBackoffNanoseconds
}
"""
check("production retry policy exists", !productionPolicy.isEmpty)
check("ported retry policy matches production", normalized(productionPolicy) == normalized(portSource))
check("one retry only", Port.compactSummaryRetryLimit == 1 && Port.compactSummaryRetryDelay(attempt: 0, hasPartialOutput: false, isCancelled: false) != nil && Port.compactSummaryRetryDelay(attempt: 1, hasPartialOutput: false, isCancelled: false) == nil)
check("retry is suppressed after partial output", Port.compactSummaryRetryDelay(attempt: 0, hasPartialOutput: true, isCancelled: false) == nil)
check("retry is suppressed after Stop", Port.compactSummaryRetryDelay(attempt: 0, hasPartialOutput: false, isCancelled: true) == nil)
check("backoff is short", Port.compactSummaryRetryBackoffNanoseconds < 220_000_000_000)

print("▶ testTimeoutRetryKeepsOverallDeadline")
check("retry reuses the original overall start", production.contains("overallStartedAt: summaryStartedAt") && production.contains("startedAt: overallStartedAt"))
check("summary overall limit remains 900 seconds", production.contains("compactSummaryOverallLimit: TimeInterval = 900"))
check("idle timeout remains bounded at 120 seconds", production.contains("compactSummaryStallLimit: TimeInterval = 120"))
check("transient errors are not split into more billable requests",
      production.contains("if error is CompactSummaryStreamFailure { return false }")
        && production.contains("case .transientError:")
        && production.contains("Splitting is exactly the WRONG response"))

print("▶ testOnlyUncommittedEmptyStreamsAreRetried")
check("retry applies only to nil-status transient failures", production.contains("case .transientError(_, let statusCode) = llm") && production.contains("statusCode == nil"))
check("nonempty text marks partial output", production.contains("if !delta.isEmpty { await progress.recordText() }"))
check("partial output prevents retry", production.contains("hasPartialOutput: failure.hasPartialOutput"))
check("no partial text is exposed as a summary on failure", production.contains("CompactSummaryStreamFailure(underlying: timeout, hasPartialOutput: hasPartialOutput)"))

print("▶ testStopCancelsWatchdogConsumerAndBackoff")
check("parent cancellation cancels stream consumer", production.contains("onCancel: {\n            consumeTask.cancel()"))
check("retry sleep remains cancellation-aware", production.contains("try await Task.sleep(nanoseconds: delay)\n                    try Task.checkCancellation()"))
check("watchdog records timeout before cancellation", production.contains("await progress.recordBreach(breach)\n                    await MainActor.run { consumeTask.cancel() }"))

print("▶ testMarkerPublicationRequiresVerifiedPersistentSummary")
check("marker is verified from persistent store before cache publication", production.contains("insertCompactMarker(marker)\n        // SQLite writes are atomic") && production.contains("getCompactMarker(id: marker.id)") && production.contains("self.cachedLatestMarker = marker"))
check("failed write leaves prior marker and divider untouched", production.contains("retaining previous marker") && production.contains("statusMsg.content = \"Compaction failed: could not save the summary.\"") && production.contains("statusMsg.isCompactLoading = false"))
check("marker publication verifies summary and anchor", production.contains("storedMarker.summary == marker.summary") && production.contains("storedMarker.lastCompactedMessageId == marker.lastCompactedMessageId"))

print(failures == 0 ? "\n✅ ALL PASSED" : "\n❌ \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
