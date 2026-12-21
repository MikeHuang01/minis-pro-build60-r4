#!/usr/bin/env swift
// [T-r15-background-retry] Source contract checks for append-only background retry.

import Foundation

let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

func source(_ relativePath: String) -> String {
    (try? String(contentsOf: iosRoot.appendingPathComponent(relativePath), encoding: .utf8)) ?? ""
}

var failures = 0
func check(_ label: String, _ condition: Bool) {
    if condition {
        print("  ✅ \(label)")
    } else {
        print("  ❌ \(label)")
        failures += 1
    }
}

let rerun = source("Agent/Chat/AIChatViewModel+Rerun.swift")
let cell = source("Views/Chat/AgentCallbackCellView.swift")
let chat = source("Views/Chat/AIChatView/AIChatView.swift")

let retryStart = rerun.range(of: "func retryFailedBackgroundTaskAppended(callback: AgentCallback)")
let retryBody = retryStart.flatMap { start in
    rerun[start.lowerBound...].range(of: "private static func appendedRetryToolName")
        .map { String(rerun[start.lowerBound..<$0.lowerBound]) }
} ?? ""

check("background retry function exists", !retryBody.isEmpty)
check("retry is limited to failed background callbacks",
      retryBody.contains("callback.kind == .background") && retryBody.contains("callback.status == \"failed\""))
check("retry submits an appended userRetry prompt",
      retryBody.contains("submitProgrammaticPrompt(") && retryBody.contains("origin: .userRetry"))
check("retry avoids destructive rerun routes",
      !retryBody.contains("launchRerunAgentLoop(") && !retryBody.contains("retryFromToolBlock("))
let diagnosticLines = retryBody.split(whereSeparator: \.isNewline).filter { $0.contains("logger.") }
check("retry diagnostics do not log callback output",
      diagnosticLines.allSatisfy { !$0.contains("callback.body") && !$0.contains("failure") })

check("callback row exposes background retry state", cell.contains("private var retryableBackground: Bool"))
check("callback row has a retry button identifier", cell.contains("backgroundTaskRetryButton"))
check("callback row uses the clockwise retry symbol", cell.contains("CompatSymbol.resolve(\"arrow.clockwise\")"))
check("chat routes retry notification to its view model",
      chat.contains("publisher(for: .retryFailedBackgroundTask)") &&
      chat.contains("vm.retryFailedBackgroundTaskAppended(callback: cb)"))

if failures > 0 {
    print("R15BackgroundRetryTests failed: \(failures) check(s)")
    exit(1)
}
print("R15BackgroundRetryTests passed")
