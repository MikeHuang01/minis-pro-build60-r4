//
//  BridgedToolGroupV3.swift
//  Minis - V3 chat message list (Agent/MessageList/CollectionViewMessageListV3)
//
//  Cell content for a folded run of tool calls ("Ran N tools", ToolGroupRowView);
//  expanding / collapsing is handled by +ToolFolding. Hosted by ToolGroupCellV3.
//
//  File map and split rules: CollectionViewMessageListV3.swift (this folder).
//

import SwiftUI
import UIKit
import Combine
import UniformTypeIdentifiers

/// [T-fold-consecutive-tools] Cell content for a `.toolGroup` row: the
/// folded-run summary line, laid out with the same width cap and gutter as
/// the block cells so it lines up with the capsules it stands in for.
struct BridgedToolGroupV3: View {
    @ObservedObject var message: ChatMessage
    let firstBlockId: UUID
    let group: ToolFoldPlanner.Group
    let duration: TimeInterval?
    let isExpanded: Bool
    var maxWidth: CGFloat

    /// [T-claude-tool-style] Shell calls in the run, for "Ran N commands".
    private var commandCount: Int {
        let blocks = message.blocks
        guard group.range.lowerBound >= 0, group.range.upperBound < blocks.count else { return 0 }
        // [T-claude-skill-mcp] An MCP call is a tool, not a command.
        return blocks[group.range].filter {
            if case .shellTool = $0.kind { return !ToolCallMeaning.isMCP($0) }
            return false
        }.count
    }

    /// [T-claude-rich-fold] What the run did, by kind, for the summary line.
    private var summary: ToolFoldSummary? {
        let blocks = message.blocks
        guard group.range.lowerBound >= 0, group.range.upperBound < blocks.count else { return nil }
        return ToolFoldSummary(blocks[group.range])
    }

    /// [T-claude-tool-style] The run's latest call.
    private var currentStep: AssistantBlock? {
        let blocks = message.blocks
        guard group.range.lowerBound >= 0, group.range.upperBound < blocks.count else { return nil }
        return blocks[group.range].last { $0.toolStatus != nil }
    }

    var body: some View {
        let style = ToolCallStyle.current
        ToolGroupRowView(
            firstBlockId: firstBlockId,
            toolCount: group.toolCount,
            failedCount: group.failedCount,
            cancelledCount: group.cancelledCount,
            duration: duration,
            isExpanded: isExpanded,
            commandCount: style == .claude ? commandCount : nil,
            style: style,
            currentStep: style == .claude ? currentStep : nil,
            summary: style == .claude ? summary : nil
        )
        .frame(maxWidth: maxWidth > 0 ? maxWidth : nil, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .opacity(message.isCompactedHistory ? 0.5 : 1.0)
        .accessibilityIdentifier("assistantToolGroup")
    }
}
