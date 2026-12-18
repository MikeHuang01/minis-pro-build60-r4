//
//  MessageListV3SheetPresenters.swift
//  Minis - V3 chat message list (Agent/MessageList/CollectionViewMessageListV3)
//
//  Sheets presented outside the cell tree: ToolSheetPresenter (tool detail),
//  CompactSummaryPresenter, and the transparent SheetOverlayView hosted on
//  MessageListViewController by +Setup.
//
//  File map and split rules: CollectionViewMessageListV3.swift (this folder).
//

import SwiftUI
import UIKit
import Combine
import UniformTypeIdentifiers

// MARK: - Tool Detail Sheet Presenter

/// Holds the state for the tool detail sheet, presented from a transparent overlay
/// on MessageListViewController — outside the UIHostingConfiguration cell tree.
/// This avoids the cell's `.transaction { disablesAnimations = true }` which would
/// suppress the sheet's slide-up animation, and prevents the double-present crash
/// caused by multiple cell bindings re-evaluating on shared state changes.
final class ToolSheetPresenter: ObservableObject {
    struct SheetData: Identifiable {
        let id: UUID
        let block: AssistantBlock
        let toolBlocks: [AssistantBlock]
        let toolSnapshots: [ToolSnapshotItem]
        let browserPool: BrowserTabPool?
    }

    @Published var sheetData: SheetData?

    /// [T-claude-tool-style] The call list behind a Claude-style summary line.
    struct GroupSheetData: Identifiable {
        let id: UUID
        let calls: [AssistantBlock]
        let onSelect: (AssistantBlock) -> Void
    }

    @Published var groupSheet: GroupSheetData?
    var onDismiss: (() -> Void)?
    var onBrowserTakeover: (() -> Void)?
    var onTakeoverDone: (() -> Void)?
}

// MARK: - Compact Summary Sheet Presenter

/// Same overlay pattern as ToolSheetPresenter — presents the compact summary
/// sheet outside the cell tree so `.transaction { disablesAnimations }` does
/// not suppress the sheet's slide-up animation.
final class CompactSummaryPresenter: ObservableObject {
    @Published var summary: String?
    /// Forwarded into CompactSummarySheet so its "Revert Compact" button can
    /// invoke the view-model's revertCompact() without the sheet importing it.
    var onRevert: (() -> Void)?
}

/// Transparent SwiftUI view that owns the .sheet() modifier.
/// Installed as a child UIHostingController on MessageListViewController,
/// outside any UIHostingConfiguration cell tree.
struct SheetOverlayView: View {
    @ObservedObject var toolPresenter: ToolSheetPresenter
    @ObservedObject var compactPresenter: CompactSummaryPresenter

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            // [T-agent-transcript-navbar-lost] This host is a child VC inside
            // whatever navigation controller contains the message list, so
            // SwiftUI bridges ITS navigation-bar state to that controller. Its
            // root has no title and no toolbar, so that state computes as
            // "automatic -> hidden", and it is re-applied on presentation
            // events -- i.e. exactly when the tool sheet dismisses. When the
            // containing page is a NavigationStack ROOT (the agent transcript
            // page) that hides the page's bar for good. Pin visible so the
            // bridged state can never be "hidden"; a no-op where the bar is
            // already shown.
            .compatToolbar(.visible, for: .navigationBar)
            .sheet(item: $toolPresenter.sheetData) { data in
                // [T-agent-tool-sheet-unified] Every tool block — the agent
                // block included — opens the same live sheet (this is the
                // path a tap in the collection view actually takes), with
                // human takeover wired through.
                // [T-claude-tool-detail] The Claude-style detail first; the
                // Minis Computer view behind its top-right button.
                ToolDetailRouter(
                    data: data,
                    onBrowserTakeover: toolPresenter.onBrowserTakeover,
                    onTakeoverDone: toolPresenter.onTakeoverDone
                )
            }
            .onChange(of: toolPresenter.sheetData?.id) { newVal in
                if newVal == nil {
                    toolPresenter.onDismiss?()
                }
            }
            // [T-claude-tool-style] On its own host view: two `.sheet`s on one
            // view only present the last one on iOS 14.
            .background(
                Color.clear
                    .sheet(item: $toolPresenter.groupSheet) { data in
                        ToolGroupSheet(calls: data.calls, onSelect: data.onSelect) {
                            toolPresenter.groupSheet = nil
                        }
                        .compatDetents([.medium, .large])
                    }
            )
            .sheet(isPresented: Binding(
                get: { compactPresenter.summary != nil },
                set: { if !$0 { compactPresenter.summary = nil } }
            )) {
                CompactSummarySheet(
                    summary: compactPresenter.summary ?? "",
                    onRevert: compactPresenter.onRevert
                )
            }
    }
}


// MARK: - Tool Group Sheet [T-claude-tool-style]

/// The calls folded into a Claude-style summary line, one row each on a
/// timeline: icon, what was done ("Ran" / "Read" / ...), and the call's
/// summary. A row opens that call in the tool sheet.
struct ToolGroupSheet: View {
    let calls: [AssistantBlock]
    let onSelect: (AssistantBlock) -> Void
    let onClose: () -> Void

    private var title: String {
        let commands = calls.filter { if case .shellTool = $0.kind { return !ToolCallMeaning.isMCP($0) }; return false }.count
        let others = calls.count - commands
        if commands > 0, others > 0 { return AppLocalized("Ran \(commands) commands, used \(others) tools") }
        if commands > 0 { return AppLocalized("Ran \(commands) commands") }
        return AppLocalized("Used \(others) tools")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Image(systemName: CompatSymbol.resolve("xmark"))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.primary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color(UIColor.secondarySystemBackground)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLocalized("Close"))
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(calls.enumerated()), id: \.element.id) { index, block in
                        Button { onSelect(block) } label: {
                            ToolGroupSheetRow(block: block, isLast: index == calls.count - 1)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }
}

private struct ToolGroupSheetRow: View {
    @ObservedObject var block: AssistantBlock
    let isLast: Bool

    /// [T-tool-call-icons] By what the call does, not one glyph per kind.
    private var icon: String { ToolCallIcon.symbol(block) }

    private var verb: String { ToolCallIcon.verb(block) }

    private var isFailed: Bool {
        if case .failed = block.toolStatus { return true }
        return false
    }

    private var detail: String { ToolCallIcon.detail(block) }

    /// The first actionable line; the full output stays in ToolLiveSheet.
    private var failureReason: String? { ToolCapsuleView.failureReason(block) }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 6) {
                Image(systemName: CompatSymbol.resolve(icon))
                    .font(.system(size: 16))
                    .foregroundColor(isFailed ? .red : .secondary)
                    .frame(width: 26, height: 24)
                if !isLast {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.25))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verb)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(isFailed ? .red : .primary)
                if isFailed {
                    Text(ToolFoldPlanner.wireName(block))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(.red)
                        .lineLimit(1)
                }
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 15))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                if isFailed {
                    Text(failureReason ?? AppLocalized("Tool Failed"))
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.bottom, isLast ? 4 : 18)
            Spacer(minLength: 8)
            Image(systemName: CompatSymbol.resolve("chevron.right"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.top, 4)
        }
        // Lets the timeline line run the row's full height.
        .fixedSize(horizontal: false, vertical: true)
    }
}
