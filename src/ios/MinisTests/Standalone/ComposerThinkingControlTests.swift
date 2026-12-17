#!/usr/bin/env swift
// [T-composer-thinking-strength] Thinking strength is adjustable from the
// input bar, right beside the "/" button — without opening the slash menu, the
// model sheet or Settings — and without disturbing either the slash/mention
// menus or the keyboard.
//
//   [1] placement: inside the composer's bottom row, immediately after the "/"
//       button, in the appearance that shows a "/" button at all;
//   [2] data: the levels offered are the model's own selectable tiers, plus Off;
//   [3] one write path: selecting a level goes through the view model's
//       setThinkingLevel, so clamping/persistence stay in one place;
//   [4] no interference: the control never touches focus, never opens or closes
//       the slash menu, and fits beside the row's other controls.
//
// Run: swift ComposerThinkingControlTests.swift
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
var failures = 0
func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}
/// Strips `//` comment lines: the header deliberately explains what the control
/// does NOT do (touch focus, dismiss the keyboard), and those words must not be
/// mistaken for the behaviour they rule out.
func code(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
}

// MARK: - [2] Options, mirrored from ThinkingStrengthButton.options

enum Level: String, CaseIterable { case off, low, medium, high, xhigh, max, ultra }

func options(_ levels: [Level]) -> [Level] {
    [Level.off] + levels.filter { $0 != .off }
}

check("a sparse model list keeps exactly its tiers, Off first",
      options([.high, .max]) == [.off, .high, .max])
check("Off is never offered twice", options([.off, .low, .high]) == [.off, .low, .high])
check("a model with no tiers still offers Off", options([]) == [.off])
check("a full ladder is preserved in order",
      options([.low, .medium, .high, .xhigh, .max]) == [.off, .low, .medium, .high, .xhigh, .max])

// MARK: - [1] Placement

let controls = source("Views/Chat/AIChatView/AIChatView+ComposerControls.swift")
let button = source("Views/Chat/AIChatView/Composer/ThinkingStrengthButton.swift")

let rowStart = controls.range(of: "var inputBottomRow: AnyView")
let rowEnd = controls.range(of: "private static let readAloudRowFixedWidth")
let row = (rowStart != nil && rowEnd != nil)
    ? String(controls[rowStart!.upperBound..<rowEnd!.lowerBound])
    : ""

check("the composer row exists", !row.isEmpty)
check("the control sits in the composer's bottom row", row.contains("thinkingStrengthButton"))
check("it is placed immediately after the \"/\" button",
      row.contains("slashMenuButton\n                // [T-composer-thinking-strength]")
      && row.range(of: "slashMenuButton")!.upperBound < row.range(of: "thinkingStrengthButton")!.lowerBound)
check("it belongs to the classic appearance branch (the Claude capsule already shows the level)",
      row.contains("if isClaudeComposer {\n                modelCapsuleButton\n            } else {\n                slashMenuButton"))
check("it is not rendered while dictating, so the read-aloud budget is untouched",
      controls.contains("if !voiceInputActive, vm.editingMessageIndex == nil {\n            ThinkingStrengthButton("))
check("it steps aside while a past message is being edited (that row is full on a 320pt phone)",
      controls.contains("vm.editingMessageIndex == nil {"))
check("it is inserted before the edit-exit capsule and the send controls",
      row.range(of: "thinkingStrengthButton")!.upperBound < row.range(of: "editExitButton")!.lowerBound
      && row.range(of: "thinkingStrengthButton")!.upperBound < row.range(of: "sendButton")!.lowerBound)

// MARK: - [3] Data and the single write path

check("levels come from the view model's model-derived list",
      controls.contains("levels: vm.availableThinkingLevels"))
check("the current level is the clamped, display-ready value",
      controls.contains("current: vm.currentThinkingLevel"))
check("support is the model capability flag", controls.contains("supported: vm.currentModelSupportsReasoning"))
check("selection goes through setThinkingLevel", controls.contains("onSelect: { [vm] level in vm.setThinkingLevel(level) }"))
check("the closure captures the view model, never the view",
      controls.contains("onSelect: { [vm] level in vm.setThinkingLevel(level) }"))
check("the button hardcodes no level ladder", !button.contains(".allCases") && !button.contains("case .ultra") && !button.contains("case .xhigh"))
check("the button takes its levels as data", button.contains("let levels: [ThinkingLevel]"))
check("Off is always reachable from the picker",
      button.contains("[ThinkingLevel.off] + levels.filter { $0 != .off }"))
check("an unsupported model says why instead of silently doing nothing",
      button.contains("Not supported by current model")
      && button.contains(".disabled(!supported)"))

// MARK: - [4] No interference with the menus or the keyboard

check("the control never touches the input focus",
      !code(button).contains("inputFocused") && !code(button).contains("@FocusState"))
check("the control never dismisses or opens the slash menu",
      !code(button).contains("dismissSlashMenu") && !code(button).contains("showSlashMenu"))
check("the control never resigns the keyboard",
      !code(button).contains("resignFirstResponder") && !code(button).contains("keyboard"))
check("iOS 17+ uses a Menu and older systems a confirmation dialog",
      button.contains("if #available(iOS 17.0, *)") && button.contains("compatConfirmationDialog"))
check("the legacy dialog lists the same options",
      button.contains("for level in options {") && button.contains("CompatAlertAction(level.displayName"))
check("the control names itself and states its value",
      button.contains(".accessibilityLabel(Text(LKey(\"Thinking\"")
      && button.contains(".accessibilityValue(Text(verbatim: accessibilityValue))"))
check("the strip is sized to fit the row",
      button.contains(".frame(height: 34)") && button.contains(".frame(maxWidth: 96)"))
check("the glyph is decorative rather than announced",
      button.contains(".accessibilityHidden(true)"))

// The slash menu's own thinking row must keep working: this control is an
// addition, not a replacement.
let popups = source("Views/Chat/AIChatView/AIChatView+InputPopups.swift")
check("the slash menu's /thinking row is untouched",
      popups.contains("if cmd.id == \"thinking\" {\n                            let supported = vm.currentModelSupportsReasoning"))
check("the keyboard handlers used by the composer are unchanged",
      controls.contains("composerActions.send(.caret(caret))")
      && source("Views/Chat/AIChatView/AIChatView+InputBar.swift").contains("case .returnKey: handleReturnKey(); return true"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
