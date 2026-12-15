#!/usr/bin/env swift
// Run with: swift src/ios/MinisTests/Standalone/SummaryCopyTests.swift
// Exercise the production copy policy without UIKit, then pin its chat-only
// placement and all height paths that can bypass SwiftUI measurement.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let v3 = "Agent/MessageList/CollectionViewMessageListV3/"
func source(_ name: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
        .replacingOccurrences(of: "\r\n", with: "\n")
}
func section(_ source: String, _ start: String, _ end: String) -> String {
    guard let a = source.range(of: start),
          let b = source.range(of: end, range: a.upperBound..<source.endIndex) else {
        fatalError("Missing source section: \(start) … \(end)")
    }
    return String(source[a.upperBound..<b.lowerBound])
}
func check(_ ok: Bool, _ name: String) {
    guard ok else { fatalError("Failed: \(name)") }
    print("PASS: \(name)")
}

let view = try source("Views/Chat/AssistantBlockView.swift")
let policy = section(view, "// BEGIN AssistantTextCopy", "// END AssistantTextCopy")
let probe = #"""
import Foundation
enum Kind { case text, thinking, shellTool, info, delegateTool }
final class AssistantBlock {
    var kind: Kind
    var content: String
    init(_ kind: Kind, _ text: String) { self.kind = kind; content = text }
}
\#(policy)
let first = AssistantBlock(.text, "  **第一段**\n\n```swift\nprint(42)\n```\n")
let last = AssistantBlock(.text, "第二段 🎉")
let turn = [first, AssistantBlock(.thinking, "reasoning"), AssistantBlock(.shellTool, "tool output"),
            AssistantBlock(.info, "ctx: 500"), AssistantBlock(.delegateTool, "tool summary"), last]
precondition(turn.compactMap { AssistantTextCopy.payload(for: $0) } == [first.content, last.content])
let tap = { AssistantTextCopy.payload(for: last) }
last.content += String(repeating: "\n流式追加", count: 10_000)
precondition(tap() == last.content)
last.kind = .thinking
precondition(tap() == nil)
precondition(AssistantTextCopy.payload(for: AssistantBlock(.text, "")) == nil)
precondition(AssistantTextCopy.cellHeight(markdownHeight: 100, content: "") == 0)
precondition(AssistantTextCopy.rowHeight > 0)
precondition(AssistantTextCopy.cellHeight(markdownHeight: 100.5, content: first.content)
             == 104.5 + AssistantTextCopy.rowHeight)
"""#
func runProbe() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString).swift")
    try probe.write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["swift", file.path]
    try process.run()
    process.waitUntilExit()
    check(process.terminationStatus == 0, "per-block payload, latest streamed text, exclusions and height")
}
try runProbe()

let button = section(view, "private struct AssistantTextCopyButton:", "// MARK: - Assistant Block View")
let row = section(view, "private var textBlockView:", "// MARK: - Tool-run folding")
let textCase = section(view, "switch block.kind {", "case .thinking:")
check(textCase.contains("case .text:") && textCase.contains("if !block.content.isEmpty")
      && textCase.contains("textBlockView") && view.contains("var showsTextCopy = false")
      && row.contains("markdownView\n            if showsTextCopy {")
      && row.contains("AssistantTextCopyButton(block: block)") && row.contains(".id(block.id)"),
      "button follows each non-empty text block, keyed to that block")
check(button.contains("AssistantTextCopy.payload(for: block)") && button.contains("UIPasteboard.general.string = text")
      && !button.contains("message.") && !button.contains("fullReplyText")
      && button.contains("feedback.wrappedValue == token") && button.contains("\"Copied\" : \"Copy\"")
      && button.contains("minHeight: AssistantTextCopy.rowHeight, maxHeight: AssistantTextCopy.rowHeight"),
      "tap copies only that block and shows fixed-height feedback scoped to the latest tap")
let bridge = try source(v3 + "Cells/BridgedAssistantBlockV3.swift")
let legacy = try source("Views/Chat/ChatMessageViews.swift")
let export = try source("Views/Chat/ChatExportRenderer.swift")
check([bridge, legacy].allSatisfy { $0.contains("showsTextCopy: true") && $0.contains("LKey(\"Copy All\")") }
      && !export.contains("showsTextCopy: true") && row.contains("SelectableMarkdownView(")
      && row.contains("blankTapEligible: blankTapEligible,") && row.contains("onSpeakText: onSpeakText"),
      "both chat paths retain selection and whole-turn menus; no export control")
let coord = v3 + "Coordinator/MessageListV3Coordinator+"
let firstDisplay = try source(coord + "CellConfiguration.swift")
let snapshot = try source(coord + "Snapshot.swift")
let estimate = try source(coord + "HeightEstimation.swift")
check([firstDisplay, snapshot].allSatisfy {
    $0.contains("AssistantTextCopy.cellHeight(markdownHeight: height, content: block.content)")
} && snapshot.contains("layout.setPrecalcHeight(cellHeight, at: i)")
  && estimate.contains("AssistantTextCopy.cellHeight(markdownHeight: textH + 8, content: block.content)")
  && estimate.contains("estimate.height(of: content) + AssistantTextCopy.rowHeight"),
      "first display, precalc, CT and streaming estimates reserve the action exactly once")
