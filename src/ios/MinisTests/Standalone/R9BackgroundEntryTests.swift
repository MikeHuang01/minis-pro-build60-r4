#!/usr/bin/env swift
// [T-r9-background-hang] Ninth device pass. R8 turned the Settings → Permissions
// "Background" row into a VISIBLE `NavigationLink { EnhancedBackgroundSettingsView() }`,
// yet the user still reported the tap freezing (screenshot shows 设置→权限 with the
// "后台" row highlighted). Root-cause audit of that pass pointed at work that ran
// on the Background page's FIRST FRAME rather than the navigation mechanism:
//
//   * `@StateObject private var previewPlayer = SpeechPreviewPlayer()` built an
//     `AVSpeechSynthesizer` in the helper's `init` — a synchronous speech-daemon
//     connection created while the page is being constructed.
//   * `.onAppear` called `keepAlive.refreshLocationAuthStatus()` synchronously on
//     the MainActor — synchronous locationd IPC (the same class of call that
//     tripped the scene-create watchdog).
//   * the two voice Pickers materialized 100+ menu rows per language inline on the
//     frame that was supposed to appear (catalog prefetched by Permissions).
//
// R9 makes the entry truly lazy (sheet with its own stack), defers the synthesizer
// to Preview, defers the locationd read into a Task (spinner until it lands), and
// gates the heavy Pickers behind the first committed frame.
//
// This file is a SOURCE-CONTRACT test: it reads the shipping Swift and asserts the
// structure. It deliberately FAILS on the R8 sources, so a regression cannot slip
// back in silently.
//
// Run: swift src/ios/MinisTests/Standalone/R9BackgroundEntryTests.swift
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
/// Strip `//` line comments so a doc-comment that merely NAMES a call cannot be
/// mistaken for the call itself (several checks below prove a call is absent from
/// a path, and the explanatory comments intentionally name those calls).
func stripped(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
        if let r = line.range(of: "//") { return String(line[..<r.lowerBound]) }
        return String(line)
    }.joined(separator: "\n")
}
/// Substring strictly between the end of `start` and the start of `end`.
func between(_ text: String, _ start: String, _ end: String) -> String {
    guard let a = text.range(of: start) else { return "" }
    guard let b = text.range(of: end, range: a.upperBound..<text.endIndex) else { return "" }
    return String(text[a.upperBound..<b.lowerBound])
}
var failures = 0
func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}

let permissions = source("Views/Settings/OffloadPermissionSettingsView.swift")
let background = source("Views/Settings/EnhancedBackgroundSettingsView.swift")

check("both target sources load", !permissions.isEmpty && !background.isEmpty)

// ===========================================================================
// 1) Permissions → Background entry is genuinely lazy.
// ===========================================================================

// The entry section: from the "Background" section header to the next section
// (Configuration Tool). Sliced from raw text but comments stripped before use.
let entrySection = stripped(between(permissions,
    "Section(header: Text(LKey(\"Background\")))",
    "Toggle(AppLocalized(\"Allow minis-config\")"))

check("1a: the Background row is a Button trigger, not an eager NavigationLink",
      entrySection.contains("Button {") && !entrySection.contains("NavigationLink {"))
check("1b: the destination view is NOT constructed inline in the row",
      !entrySection.contains("EnhancedBackgroundSettingsView()"))
check("1c: the row is gated on a @State trigger that starts false",
      stripped(permissions).contains("@State private var isBackgroundSheetPresented = false"))
check("1d: the destination is presented only from a lazy .sheet(isPresented:)",
      stripped(permissions).contains(".sheet(isPresented: $isBackgroundSheetPresented)"))

// Exactly one construction site, and it lives inside the sheet closure.
check("1e: EnhancedBackgroundSettingsView() is constructed exactly once in Permissions",
      stripped(permissions).components(separatedBy: "EnhancedBackgroundSettingsView()").count - 1 == 1)

// The sheet wraps the destination in its own navigation stack (so its "Background"
// title + a Done/back affordance still work without pushing into Permissions).
let sheetBody = stripped(between(permissions,
    ".sheet(isPresented: $isBackgroundSheetPresented) {",
    "\n        .toolbar {"))
check("1f: the sheet gives the subpage its own CompatNavigationStack",
      sheetBody.contains("CompatNavigationStack") && sheetBody.contains("EnhancedBackgroundSettingsView()"))
check("1g: the sheet offers an explicit dismiss control",
      sheetBody.contains("isBackgroundSheetPresented = false"))
// The Permissions page no longer wraps the destination in a push NavigationLink
// (the only allowed presenter is the lazy sheet checked in 1d/1f).
check("1h: Permissions uses no NavigationLink at all (sheet presentation only)",
      !stripped(permissions).contains("NavigationLink"))

// ===========================================================================
// 2) EnhancedBackgroundSettingsView init path does not create AVSpeechSynthesizer.
// ===========================================================================

// The whole View type (declaration through the focus-highlight MARK).
let viewStruct = stripped(between(background,
    "struct EnhancedBackgroundSettingsView: View {",
    "// MARK: - Focus highlight"))
check("2a: the View struct never mentions AVSpeechSynthesizer",
      !viewStruct.contains("AVSpeechSynthesizer"))

// The preview helper class.
let player = stripped(between(background,
    "final class SpeechPreviewPlayer",
    "// AVSpeechSynthesizer delivers delegate callbacks"))
check("2b: the preview player holds an OPTIONAL synthesizer, built on demand",
      player.contains("private var synthesizer: AVSpeechSynthesizer?"))
check("2c: no eager stored 'let synthesizer = AVSpeechSynthesizer()' remains",
      !player.contains("private let synthesizer = AVSpeechSynthesizer()")
      && !player.contains("let synthesizer = AVSpeechSynthesizer()"))
check("2d: the player has no override init() that wires/builds the synthesizer",
      !player.contains("override init()"))
check("2e: the synthesizer is only created inside the lazy factory",
      player.contains("let created = AVSpeechSynthesizer()")
      && player.components(separatedBy: "AVSpeechSynthesizer()").count - 1 == 1)
// The @StateObject still exists (helper is cheap now), but the helper's init is trivial.
check("2f: the view still owns the helper via @StateObject (no functional loss)",
      background.contains("@StateObject private var previewPlayer = SpeechPreviewPlayer()"))

// ===========================================================================
// 3) onAppear does no synchronous heavy IPC; it is deferred into a Task.
// ===========================================================================

let onAppearRaw = between(background, ".onAppear {", "// MARK: - Voice Picker")
let onAppear = stripped(onAppearRaw)
check("3a: onAppear defers locationd refresh + catalog prefetch into a Task",
      onAppear.contains("Task { @MainActor in")
      && onAppear.contains("keepAlive.refreshLocationAuthStatus()")
      && onAppear.contains("voiceCatalog.prefetchIfNeeded()"))

let onAppearPrefix: String
if let r = onAppearRaw.range(of: "Task { @MainActor in") {
    onAppearPrefix = String(onAppearRaw[..<r.lowerBound])
} else {
    onAppearPrefix = onAppearRaw
}
let beforeTask = stripped(onAppearPrefix)
check("3b: nothing synchronous (locationd / catalog) runs before the Task",
      !beforeTask.contains("refreshLocationAuthStatus")
      && !beforeTask.contains("prefetchIfNeeded"))
check("3c: the location-status row shows a spinner until the deferred read lands",
      background.contains("if didRefreshLocationStatus {")
      && background.contains("@State private var didRefreshLocationStatus = false"))

// ===========================================================================
// 4) First screen never waits on the voice catalog / heavy Pickers.
// ===========================================================================

check("4a: the voice Pickers are gated behind the first committed frame",
      background.contains("voiceCatalog.isReadyForCurrentLanguage, firstFrameDone")
      && background.contains("@State private var firstFrameDone = false"))
check("4b: when the catalog isn't ready the section shows lightweight Loading",
      background.contains("} else if !voiceCatalog.isReadyForCurrentLanguage {")
      && background.contains("Text(AppLocalized(\"Loading…\"))"))
check("4c: the voice Pickers themselves are preserved (feature not deleted)",
      background.contains("voicePicker(label: \"English Voice\"")
      && background.contains("choices: voiceCatalog.english")
      && background.contains("choices: voiceCatalog.chinese"))

// ===========================================================================
// 5) Navigation title + key Background copy are preserved.
// ===========================================================================

check("5a: the subpage title is still Background",
      background.contains(".navigationTitle(LKey(\"Background\"))"))
check("5b: the Permissions title is still Permissions",
      permissions.contains(".navigationTitle(LKey(\"Permissions\"))"))
check("5c: the Permissions entry keeps its Background label and classic icon",
      permissions.contains("Text(LKey(\"Background\"))")
      && permissions.contains("SettingsRowIcon(symbol: \"location.circle.fill\", classic: true)"))

let requiredCopy = [
    "Enhanced Background Execution",
    "Background Speak",
    "Live Activity",
    "Task Notifications",
    "Task Status Privacy",
    "Location Tracking",
    "Reset to Defaults",
    "Preview",
    "Keep-Alive",
    "Location Permission",
]
for phrase in requiredCopy {
    check("5d: keeps copy/toggle '\(phrase)'", background.contains(phrase))
}

// ===========================================================================
// 6) The l10n keys the entry relies on already exist (no new key required).
// ===========================================================================

let catalogURL = root.appendingPathComponent("Localizable.xcstrings")
let catalogData = (try? Data(contentsOf: catalogURL)) ?? Data()
let catalog = (try? JSONSerialization.jsonObject(with: catalogData)) as? [String: Any]
let strings = catalog?["strings"] as? [String: Any] ?? [:]
check("6a: the string catalog loads", catalog != nil && !strings.isEmpty)
for key in ["Background", "Done", "Loading…", "Preview", "Reset to Defaults"] {
    check("6b: catalog already has '\(key)'", strings[key] != nil)
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
