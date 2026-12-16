#!/usr/bin/env swift
// Run with: swift src/ios/MinisTests/Standalone/SummaryCopyTests.swift
// Pin result-card copy semantics separately from whole-reply / tool-details copy.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ name: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
        .replacingOccurrences(of: "\r\n", with: "\n")
}
func check(_ ok: Bool, _ name: String) {
    guard ok else { fatalError("Failed: \(name)") }
    print("PASS: \(name)")
}

let helper = try source("Views/Chat/HelperBlockView.swift")
let card = helper.components(separatedBy: "struct HelperDetailCard: View {").last ?? ""
let resultText = card.components(separatedBy: "static func resultText(_ block: AssistantBlock) -> String? {").last ?? ""
let runSummary = card.components(separatedBy: "static func runSummary(_ block: AssistantBlock) -> String? {").last ?? ""
check(resultText.contains("obj[\"result\"]")
      && resultText.contains("obj[\"last_message\"]")
      && resultText.contains("obj[\"detail\"]"),
      "result copy source follows the Result/Last message body priority")
check(resultText.contains("c.hasPrefix(\"◐\") ? nil : c"),
      "progress payloads are not exposed as final-result copy")
check(card.contains("ResultCopyButton { Self.resultText(block) }")
      && card.contains("trailing: {"),
      "Result/Last message card has a right-side copy action")
check(card.contains("UIPasteboard.general.string = value")
      && card.contains("DispatchQueue.main.asyncAfter(deadline: .now() + 1.5)"),
      "tap copies the displayed result text and shows short confirmation")
let resultCardStart = card.range(of: "AgentDetailCard(title: resultTitle")?.lowerBound ?? card.endIndex
let resultCardEnd = card.range(of: "// [T-subagent-detail-rich] Steer or stop", range: resultCardStart..<card.endIndex)?.lowerBound ?? card.endIndex
let resultCard = String(card[resultCardStart..<resultCardEnd])
check(resultCard.contains("Self.resultText(block)") && !resultCard.contains("runSummary(block)"),
      "result card does not copy tool/turn/token statistics")
check(!helper.contains("AssistantTextCopy") && !helper.contains("showsTextCopy"),
      "result-card copy is separate from per-text-block/full-reply copy")

let assistant = try source("Views/Chat/AssistantBlockView.swift")
let legacy = try source("Views/Chat/ChatMessageViews.swift")
let bridge = try source("Agent/MessageList/CollectionViewMessageListV3/Cells/BridgedAssistantBlockV3.swift")
check(!assistant.contains("AssistantTextCopy") && !legacy.contains("showsTextCopy: true")
      && !bridge.contains("showsTextCopy: true"),
      "ordinary assistant blocks no longer add a copy button beneath every paragraph")
check(legacy.contains("LKey(\"Copy All\")") && bridge.contains("LKey(\"Copy All\")")
      && assistant.contains("LKey(\"Copy Tool Details\")"),
      "whole-reply and detailed tool copy remain available with their original semantics")
let toolSheet = try source("Views/Chat/ToolLiveSheet.swift")
check(toolSheet.contains("DetailCodeCard(text: outputText)")
      && toolSheet.contains("UIPasteboard.general.string = text"),
      "existing tool output card copy affordance remains intact")
print("SummaryCopyTests passed")
