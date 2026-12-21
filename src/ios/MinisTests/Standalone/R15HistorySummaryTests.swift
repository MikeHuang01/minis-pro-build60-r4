#!/usr/bin/env swift
// R15 regression checks for internal folded background-result history rows.
import Foundation

let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func readIOS(_ rel: String) -> String {
    (try? String(contentsOf: ios.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}
let callback = readIOS("Agent/Jobs/AgentCallback.swift")
let models = readIOS("Agent/Chat/ChatStoreModels.swift")
let persistence = readIOS("Agent/Chat/AIChatViewModel+Persistence.swift")

var failures = 0
func check(_ label: String, _ ok: Bool) {
    if ok { print("PASS \(label)") } else { print("FAIL \(label)"); failures += 1 }
}

// Extract and execute the actual Foundation-only detector, without compiling
// AgentCallback's unrelated app dependencies.
let signature = "static func isFoldedBackgroundSummary(_ text: String) -> Bool {"
var extracted = ""
if let start = callback.range(of: signature) {
    var depth = 0
    var cursor = start.lowerBound
    var seenOpen = false
    while cursor < callback.endIndex {
        let char = callback[cursor]
        if char == "{" { depth += 1; seenOpen = true }
        if char == "}" { depth -= 1 }
        cursor = callback.index(after: cursor)
        if seenOpen && depth == 0 { extracted = String(callback[start.lowerBound..<cursor]); break }
    }
}
check("detector source extracted", !extracted.isEmpty)
let detector = extracted.replacingOccurrences(of: signature, with: "func isFoldedBackgroundSummary(_ text: String) -> Bool {")
let reminderSignature = "static func isInternalSystemReminder(_ text: String) -> Bool {"
let reminderStart = callback.range(of: reminderSignature)
var reminder = ""
if let start = reminderStart {
    var depth = 0
    var cursor = start.lowerBound
    var seenOpen = false
    while cursor < callback.endIndex {
        let char = callback[cursor]
        if char == "{" { depth += 1; seenOpen = true }
        if char == "}" { depth -= 1 }
        cursor = callback.index(after: cursor)
        if seenOpen && depth == 0 { reminder = String(callback[start.lowerBound..<cursor]); break }
    }
}
check("reminder helper source extracted", !reminder.isEmpty)
let reminderFunction = reminder.replacingOccurrences(of: reminderSignature, with: "func isInternalSystemReminder(_ text: String) -> Bool {")
let harness = #"""
import Foundation
var failures = 0
func check(_ label: String, _ ok: Bool) {
    if ok { print("PASS \(label)") } else { print("FAIL \(label)"); failures += 1 }
}
"""# + "\n" + detector + "\n" + reminderFunction + "\n" + #"""
let fixtures = [
    "[Background task bg-0138a8ef — 完成, 58s]\nBackground task bg-0138a8ef has finished. Its output follows.\n[ran on: linux]\nouter setup and restore syntax OK",
    "[Background task bg-1 — failed]\noutput body",
    "[Background task bg-2 — Done, 1m11s]\noutput body",
]
for (index, fixture) in fixtures.enumerated() { check("summary fixture \(index + 1)", isFoldedBackgroundSummary(fixture)) }
check("ordinary English text", !isFoldedBackgroundSummary("Background task failed"))
check("missing em dash", !isFoldedBackgroundSummary("[Background task x status]\nbody"))
check("missing closing bracket", !isFoldedBackgroundSummary("[Background task x — Done\nbody"))
check("empty string", !isFoldedBackgroundSummary("  \n  "))
check("empty job id", !isFoldedBackgroundSummary("[Background task  — Done]"))
check("system reminder", isInternalSystemReminder("  <system-reminder>hidden note</system-reminder>  "))
print(failures == 0 ? "HARNESS_ALL_PASS" : "HARNESS_FAILURES \(failures)")
exit(failures == 0 ? 0 : 1)
"""#
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("r15-history-summary-\(UUID().uuidString).swift")
try! ("import Foundation\n" + harness).write(to: tmp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmp) }
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
proc.arguments = ["swift", tmp.path]
let pipe = Pipe()
proc.standardOutput = pipe
proc.standardError = pipe
do { try proc.run() } catch { print("could not launch swift: \(error)"); exit(1) }
let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
proc.waitUntilExit()
print(output)
check("detector harness executed successfully", proc.terminationStatus == 0 && output.contains("HARNESS_ALL_PASS"))

check("carrier is user-only and nonempty", models.contains("var isInternalResultCarrier: Bool") && models.contains("guard role == .user, !parts.isEmpty"))
check("carrier whitelist accepts tool results and internal notes", models.contains("case .toolResult:") && models.contains("AgentCallback.isFoldedBackgroundSummary(text)"))
check("carrier requires a tool result or meaningful internal note", models.contains("return hasToolResult || hasInternalNote") && models.contains("if !trimmed.isEmpty { hasInternalNote = true }"))
check("ordinary text is rejected", models.contains("guard isInternal else { return false }"))
check("mediaRef and toolUse are rejected by the whitelist", models.contains("default:\n                return false"))
check("legacy pure tool-result property preserved", models.contains("var isToolResultOnly: Bool") && models.contains("parts.allSatisfy"))
if let historyAppend = persistence.range(of: "loadedHistory.append(agentMsg)"),
   let internalSkip = persistence.range(of: "raw.isToolResultOnly || raw.isInternalResultCarrier") {
    check("history appended before UI skip", historyAppend.lowerBound < internalSkip.lowerBound)
    let afterSkip = persistence[internalSkip.lowerBound...]
    let skipBody = afterSkip.prefix(while: { $0 != "\n" })
    let nearby = afterSkip.dropFirst(skipBody.count).prefix(500)
    check("skip still applies tool results", nearby.contains("Self.applyToolResults(from: raw, to: assistant, mediaResolver: resolver)"))
} else {
    check("history appended before UI skip", false)
    check("skip still applies tool results", false)
}

if failures > 0 || proc.terminationStatus != 0 {
    print("R15HistorySummaryTests FAILED (\(failures) failures, harness status=\(proc.terminationStatus))")
    exit(1)
}
print("R15HistorySummaryTests passed")
