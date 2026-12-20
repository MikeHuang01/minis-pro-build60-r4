#!/usr/bin/env swift
// R10 source contracts for the model-optimization list and append-only AI retry.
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

let tools = source("Views/Settings/ToolsSettingsView.swift")
let blockView = source("Views/Chat/AssistantBlockView.swift")
let toolSheet = source("Views/Chat/ToolLiveSheet.swift")
let rerun = source("Agent/Chat/AIChatViewModel+Rerun.swift")
let programmatic = source("Agent/Chat/AIChatViewModel+ProgrammaticPrompt.swift")

check("model optimisation rows are deduplicated by model id",
      tools.contains("unique[entry.model.id] == nil")
      && tools.contains("var unique: [String: ModelEntry] = [:]")
      && tools.contains("ForEach(visibleModels)"))
check("swipe-left removes a row only from the optimisation list and clears its override",
      tools.contains(".swipeActions(edge: .trailing)") 
      && tools.contains("ModelOptimizationSettings.setHidden(true, for: modelID)")
      && tools.contains("setMode(inherit, for: modelID)")
      && tools.contains("hiddenModelsKey = \"agent.model.optimization.hiddenModelIDs\""))
check("Add Existing Model restores only configured eligible models",
      tools.contains("AppLocalized(\"Add Existing Model\")")
      && tools.contains("ForEach(hiddenModels)")
      && tools.contains("restoreModel(entry.model.id)")
      && tools.contains("ModelOptimizationSettings.supportsPerModel(entry.model.id)"))

check("failed-step retry is append-only: no rewind or message deletion",
      rerun.contains("func retryFailedToolStepAppended(blockId: UUID) -> ProgrammaticSubmitOutcome")
      && rerun.contains("return submitProgrammaticPrompt(prompt, origin: .userRetry, silent: false, bypassContextPrompt: true)")
      && !rerun.contains("func retryFailedToolStepAppended(blockId: UUID) -> ProgrammaticSubmitOutcome {\n        settlePendingStop")
      && programmatic.contains("case userRetry"))
check("all three failed-step refresh controls ask before retrying",
      blockView.contains("@State private var showRetryConfirmation = false")
      && blockView.contains("Button { showRetryConfirmation = true } label:")
      && blockView.contains("vm.retryFailedToolStepAppended(blockId: block.id)")
      && toolSheet.contains("vm.retryFailedToolStepAppended(blockId: block.id)")
      && toolSheet.contains("accessibilityIdentifier(\"toolSheetRetryButton\")")
      && toolSheet.contains("accessibilityIdentifier(\"toolDetailRetryButton\")")
      && toolSheet.contains("Button { showRetryConfirmation = true } label:"))
check("failed-step buttons no longer post the destructive rerun notification",
      !blockView.contains("NotificationCenter.default.post(name: .rerunFromToolBlock, object: nil,\n                                        userInfo: [\"blockId\": block.id])")
      && !toolSheet.contains("NotificationCenter.default.post(name: .rerunFromToolBlock"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
