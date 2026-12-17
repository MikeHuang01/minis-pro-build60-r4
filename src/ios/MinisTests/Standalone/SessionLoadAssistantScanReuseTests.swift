#!/usr/bin/env swift
// [T-session-load-assistant-scan-reuse] Regression contract for the release
// hot path in AIChatViewModel+Persistence.loadSession: assistant messages are
// filtered once and reused for the diagnostic count and Phase 2b precache;
// per-block diagnostic preprocessing is compiled out of Release builds.
import Foundation

let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: ios.appendingPathComponent("Agent/Chat/AIChatViewModel+Persistence.swift"), encoding: .utf8)
var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}

check("assistant messages are filtered once for diagnostics and precache",
      source.components(separatedBy: "let assistantMessages = loadedUIMessages.filter { $0.role == .assistant }").count - 1 == 1
      && source.contains("let assistantMsgCount = assistantMessages.count")
      && source.contains("? Array(assistantMessages.suffix(precacheTail))")
      && !source.contains("let assistantMessages = loadedUIMessages.filter { $0.role == .assistant }\n        let precacheTargets"))
check("per-block diagnostic scan is compiled out of Release",
      source.contains("#if DEBUG\n        for (assistantIndex, aMsg) in assistantMessages.enumerated() {")
      && source.contains("[BlocksLost] MERGE assistant[\\(assistantIndex)]")
      && source.contains("blocks=[\\(textBlocks.joined(separator: \" \"))]")
      && source.contains("        #endif\n\n        // Finalize any tool blocks still seeded as .running"))
check("actual merge log and workload ordering remain",
      source.contains("logger.info(\"[BlocksLost] MERGE totalUIMessages=\\(loadedUIMessages.count) assistantMessages=\\(assistantMsgCount) sid=")
      && source.contains("let precacheTail = Self.coldLoadPrecacheTailMessages"))

print(failures == 0 ? "ALL PASSED" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
