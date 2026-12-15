#!/usr/bin/env swift
// Exercise the actual stream gate; no networking, speech, UIKit or sleep.
import Foundation
let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) throws -> String {
    try String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)
}
let sse = try source("Agent/Chat/AIChatViewModel+SSEStream.swift")
let ui = try source("Agent/Chat/AIChatViewModel+StreamingUI.swift")
let logger = try source("Debug/StreamingHangLogger.swift")
let start = sse.range(of: "// BEGIN StreamPacing")!.upperBound
let end = sse.range(of: "// END StreamPacing")!.lowerBound
let program = "import Foundation\n" + String(sse[start..<end]) + #"""

var a = StreamPacing(), b = StreamPacing()
let pieces = ["👩", "\u{200d}", "💻", "e", "\u{301}", "\r", "\n", "```swift\n", "let n = 1\n", "```\n"]
var text = ""
for piece in pieces {
    a.append(piece); text += piece
    precondition(a.length == text.utf16.count)
}
precondition(a.takeBatch(now: 1))
precondition(!a.takeBatch(now: 2))
b.append("first"); precondition(b.takeBatch(now: 1))
a.append(String(repeating: "#", count: 50) + "\n")
precondition(!a.takeBatch(now: 1.01) && a.takeBatch(now: 1.11))
b.append("smooth → batched"); b.resumeBatches(); precondition(b.takeBatch(now: 1.01))
a = StreamPacing(); a.append("after tool"); precondition(a.takeBatch(now: 1.12))
precondition(b.length == "firstsmooth → batched".utf16.count)
var long = StreamPacing(), updates = 0
let row = "| 中文 | **code** | `😀` |\n"
let began = ProcessInfo.processInfo.systemUptime
var maxBatchMs = 0.0
for block in 0..<100 {
    let t = ProcessInfo.processInfo.systemUptime
    for index in 0..<1000 {
        let tick = block * 1000 + index
        long.append(row)
        if long.takeBatch(now: Double(tick) / 1000) { updates += 1 }
    }
    maxBatchMs = max(maxBatchMs, (ProcessInfo.processInfo.systemUptime - t) * 1000)
}
precondition(long.length == row.utf16.count * 100_000)
precondition((50...60).contains(updates))
print("PASS: simulated 100s, 100000 deltas, batches=\(updates), max1000GateMs=\(maxBatchMs), wallMs=\((ProcessInfo.processInfo.systemUptime - began)*1000); not device layout time")
"""#
let file = FileManager.default.temporaryDirectory.appendingPathComponent("StreamGate-\(UUID()).swift")
try program.write(to: file, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: file) }
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
p.arguments = ["swift", file.path]
try p.run(); p.waitUntilExit()
precondition(p.terminationStatus == 0)
precondition(sse.contains("pacing.append(text)") && sse.contains("pacing.takeBatch(now:"))
precondition(!sse.contains("let len = result.assistantText.count") && !sse.contains("forLength: result.thinkingText.count"))
precondition(sse.contains("result.assistantText = \"\"\n                result.spokenTextOffset = 0\n                pacing = StreamPacing()"))
precondition(ui.contains("flushDeferredStreamingTextUpdateIfNeeded()") && ui.contains("HangDetector.mark(\"stream apply\")"))
precondition(logger.contains("[StreamPerf]") && logger.contains("appliedHz=") && logger.contains("maxSevereMs="))
precondition(!logger.contains("walkSubviews") && !logger.contains("text.count") && !logger.contains("markdown.count"))
