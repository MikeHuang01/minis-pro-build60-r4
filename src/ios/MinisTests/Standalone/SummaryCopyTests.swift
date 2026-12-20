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

// [T-tool-doc-contrast] The classic "Minis Pro 电脑" document/output card used a
// hardcoded near-black background in BOTH schemes, so light mode drew black
// text on it. Pin the adaptive surface/text and official About page contract.
let colors = try source("Views/Chat/AIChatView/Support/ChatColors.swift")
let textCard = (toolSheet.components(separatedBy: "private struct ComputerTextCardStyle: ViewModifier {").last ?? "")
    .components(separatedBy: "// MARK: - Numbered diff").first ?? ""
check(textCard.contains("ChatColors.documentCardBg")
      && !textCard.contains(".background(Color(white: 0.12))"),
      "document card surface follows the system appearance, not a hardcoded near-black")
check(!toolSheet.contains("ComputerViewStyle.current == .cards ? .primary : accentColor")
      && toolSheet.contains(".foregroundColor(ChatColors.documentCardText)"),
      "tool document text is label-coloured in both Minis Computer styles")
check(colors.contains("static let documentCardBg = Color(UIColor.secondarySystemBackground)")
      && colors.contains("static let documentCardText = Color(UIColor.label)"),
      "document card palette uses adaptive system colours for light and dark")
let about = try source("Views/Settings/AboutView.swift")
check(about.contains("Text(AppLocalized(\"Minis\"))")
      && about.contains(".frame(maxWidth: .infinity, alignment: .center)"),
      "About has the centered Minis title and hero layout")
check(about.contains("AppLocalized(\"Version %@\")")
      && about.contains("AppLocalized(\"Built %@\")")
      && about.contains("AppLocalized(\"Channel: %@\")")
      && about.contains("Text(environmentLine)"),
      "About shows localized version, build, channel and environment metadata")
check(about.contains("AppLocalized(\"Minis is your fully local, fully private on-device Agent.\")")
      && !about.contains("Minis Pro is Your Fully Local")
      && !about.contains("contributorTitle"),
      "About uses the official description and keeps no legacy contributor layout")
check(about.contains("Text(AppLocalized(\"Modified by MikeHuang01\"))")
      && about.contains(".font(.caption)")
      && about.contains("Color(UIColor.tertiaryLabel)"),
      "About restores the secondary-author credit line beneath the channel info")
check(about.contains("App Store") && about.contains("deviceEnvironment.info.isTrollStore")
      && about.contains("SideLoad") && about.contains("appStoreReceiptURL"),
      "About reports App Store only for a receipt, otherwise TrollStore or SideLoad")
check(about.contains("AppLocalized(\"GitHub Repository\")")
      && about.contains("AppLocalized(\"Report an Issue\")")
      && about.contains("SettingsRowIcon(symbol: \"link\", color: .blue)")
      && about.contains("SettingsRowIcon(symbol: \"exclamationmark\", color: .blue)")
      && about.contains("arrow.up.right.square")
      && !about.contains("classic: true"),
      "About keeps both official links with blue disc icons and external-link arrows")
print("SummaryCopyTests passed")
