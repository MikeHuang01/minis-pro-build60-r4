#!/usr/bin/env swift
// [T-helper-safe-resume-retry] Regression checks for safe sub-agent retry.
//
// The app is iOS-only. This standalone test mirrors the pure retry classifier
// cases and checks that production routing resumes the existing child session,
// bounds automatic retries, persists retry state, and exposes a manual action.
// Run on macOS: swift HelperSafeResumeRetryTests.swift
import Foundation

let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ rel: String) -> String {
    (try? String(contentsOf: iosRoot.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}
var failures = 0
func check(_ label: String, _ condition: Bool) {
    print(condition ? "  ✅ \(label)" : "  ❌ \(label)")
    if !condition { failures += 1 }
}

// Port of HelperRunner.isTransientHelperFailure's public decision contract.
func retryable(_ status: String, _ error: String?, userCancelled: Bool = false,
               stoppedForTimeout: Bool = false) -> Bool {
    if status == "cancelled" || status == "completed" || status == "rejected"
        || (userCancelled && !stoppedForTimeout) { return false }
    let s = (error ?? "").lowercased()
    if ["user stop", "user cancelled", "user canceled", "401", "403", "unauthorized",
        "forbidden", "api key", "credential", "authentication"].contains(where: s.contains) { return false }
    for code in 400...499 where code != 408 && code != 425 && code != 429 {
        if s.contains("\(code)") { return false }
    }
    if status == "timeout" && stoppedForTimeout { return true }
    return ["timeout", "timed out", "429", "rate limit", "too many requests", "503", "502", "504",
            "529", "overload", "service unavailable", "408", "425", "network", "connection reset",
            "connection lost", "offline", "temporarily unavailable", "-1001", "-1005"]
        .contains(where: s.contains)
}

check("runner timeout may safely resume the existing child", retryable("timeout", nil, userCancelled: true, stoppedForTimeout: true))
check("429 / rate limit is transient", retryable("failed", "HTTP 429: rate limit"))
check("503 / overloaded is transient", retryable("failed", "503 service unavailable"))
check("network interruption is transient", retryable("failed", "connection reset by peer"))
check("401 auth is never automatically retried", !retryable("failed", "401 unauthorized"))
check("permanent 400 is not retried", !retryable("failed", "HTTP 400 bad request"))
check("user cancellation is not retried", !retryable("cancelled", "cancelled", userCancelled: true))
check("user stop is not classified as runner timeout", !retryable("failed", "user stop", userCancelled: true))
check("a completed child does not auto-resume", !retryable("completed", ""))

let runner = source("Agent/Jobs/HelperRunner.swift")
let registry = source("Agent/Jobs/AgentJobRegistry.swift")
let view = source("Views/Chat/HelperBlockView.swift")
let model = source("Agent/Jobs/HelperModelIdentity.swift")
let loop = source("Agent/Chat/AIChatViewModel+AgentLoop.swift")
check("production classifier excludes auth and permanent 4xx", runner.contains("nonisolated static func isTransientHelperFailure")
      && runner.contains("for code in 400...499 where code != 408 && code != 425 && code != 429"))
check("auto retry is capped at two and backs off", runner.contains("maxAutomaticHelperRetries = 2")
      && runner.contains("helperRetryDelaySeconds(after: nextAttempt)"))
let resumeImpl = runner.range(of: "func resumeInterruptedHelper(childSessionId childId:")
    .map { String(runner[$0.lowerBound...]) } ?? ""
check("retry reuses child transcript rather than creating a new delegation", resumeImpl.contains("child.submitProgrammaticPrompt(Self.helperResumeNotice")
      && runner.contains("child.submitProgrammaticPrompt(Self.helperResumeNotice")
      && !resumeImpl.contains("createSession("))
check("resume path has per-child reentrancy claim", registry.contains("claimHelperResume(childSessionId:")
      && runner.contains("guard registry.claimHelperResume(childSessionId: childId)"))
check("retryability and attempt count persist into payload", runner.contains("payload[\"retryable\"] =")
      && runner.contains("payload[\"automatic_retry_attempt\"] =")
      && runner.contains("payload[\"retry_state\"] = \"automatic\""))
check("helper card exposes manual retry for retryable terminal failures", view.contains("canManuallyRetry(info)")
      && view.contains("Retry sub agent"))
check("fallback transition stores source identity and is formatted from/to", model.contains("model_fallback_from_entry_id")
      && model.contains("static func formatFallbackTransition(from: String, to: String, template: String)"))
check("chat fallback notice uses from/to localization key", loop.contains("Switched from %@ to %@ after a rate limit or error"))
check("a refused auto-resume restores manual retry affordance", runner.contains("markHelperRetryReadyForManualRetry(toolUseId: toolUseId)")
      && runner.contains("updated.removeValue(forKey: \"retry_state\")"))

let identityTests = source("MinisTests/HelperModelIdentityTests.swift")
check("unit test covers fallback source payload recovery and legacy nil", identityTests.contains("testFallbackTransitionPreservesSourceAndGroupAcrossPayloadRecovery")
      && identityTests.contains("testLegacyPayloadDefaultsFallbackSourceToNil"))

print(failures == 0 ? "\n✅ ALL PASSED" : "\n❌ \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
