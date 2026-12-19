#!/usr/bin/env swift
// [T-background-settings-reachable] The enhancement existed, but the normal
// Settings root had no row for its destination: after the OS reclaimed a
// backgrounded process, the in-memory interruption banner is not a dependable
// route back to the control. This pins both reachability and the behavior the
// control is expected to change, without building the app or installing it.
//
// Run: swift BackgroundSettingsReachabilityTests.swift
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

let settings = source("Views/Settings/SettingsSheet.swift")
let background = source("Views/Settings/EnhancedBackgroundSettingsView.swift")
let permissions = source("Views/Settings/OffloadPermissionSettingsView.swift")
let manager = source("Agent/Background/BackgroundKeepAliveManager.swift")

// The two footers that used to be raw literals: line 30's master description
// (already AppLocalized before this change, but with NO catalog entry, so it
// stayed English in every language) and line 42's Continued Processing footer
// (a bare `Text("…")` — not localized at all).
let masterFooter = "Helps agent tasks continue when the app is in the background, subject to iOS background limits; iOS may still suspend or terminate the app. Shows progress via Live Activity on the Lock Screen and Dynamic Island. Also turns on Background Speak so text-to-speech narration keeps playing."
let continuedFooter = "Requests continued background processing and shows a Minis task status; iOS still decides whether and how long the task may continue."
let continuedToggleTitle = "Prefer Continued Background Processing (iOS 26+)"

check("normal Settings list exposes Enhanced Background Execution",
      settings.components(separatedBy: "Text(AppLocalized(\"Enhanced Background Execution\"))").count - 1 == 1
      && settings.contains("EnhancedBackgroundSettingsView()"))
check("the background Settings destination remains available",
      settings.contains("case .background:\n                EnhancedBackgroundSettingsView()"))
check("the visible control toggles the existing master preference",
      background.contains("Toggle(AppLocalized(\"Enhanced Background Execution\"), isOn: $keepAlive.enhancedBackgroundEnabled)"))

// [T-background-voice-prefetch] The catalog is still primed while Permissions
// is visible, but navigation no longer WAITS for it.
//
// [T-settings-row-white-screen] Seventh device pass: the old flow armed a
// hidden `NavigationLink(isActive: $showBackgroundSettings)` whose destination
// re-read that same flag, and the row only navigated once the voice catalog had
// loaded. On the device that produced two visible defects — a blank extra row
// under "Background" (the hidden link was a List row of its own) and an
// all-white pushed screen (the `isEnabled` flag and the destination's own read
// of it disagreed for one pass, so the closure yielded `EmptyView`).
//
// The row is now a plain Button that captures a value and the push is
// value-driven; the subpage renders its own "Loading…" state for the voice
// section, so navigation never depends on the catalog. The prefetch itself is
// unchanged and still starts from this page.
check("Permissions prefetches the voice catalog without gating navigation on it",
      permissions.contains("voiceCatalog.prefetchIfNeeded()")
      && permissions.contains("backgroundPage = .background")
      && !permissions.contains("pendingBackgroundNavigation")
      && !permissions.contains("NavigationLink(isActive"))
check("the Background subpage is pushed by value, not by re-read state",
      permissions.contains("swipeEditDestination(item: $backgroundPage)")
      && permissions.contains("EnhancedBackgroundSettingsView()"))
check("the Background row restores the original r2 bare icon",
      permissions.contains("SettingsRowIcon(symbol: \"location.circle.fill\", classic: true)")
      && !permissions.contains("settingsIconChrome(Color(UIColor.systemIndigo)"))
check("system speech voices are queried only by the detached catalog loader",
      background.contains("Task.detached(priority: .utility)")
      && background.contains("AVSpeechSynthesisVoice.speechVoices()")
      && background.contains("if voiceCatalog.isReadyForCurrentLanguage")
      && background.contains("voiceCatalog.prefetchIfNeeded()"))

// [T-background-settings-footer-localization] Every user-visible string in
// this page must go through AppLocalized, and the two footers above must
// resolve in the catalog. A raw `Toggle("…")` / `Text("…")` renders English in
// all 18 locales no matter what the catalog holds — that is exactly how the
// Continued Processing footer shipped untranslated.
check("the Continued Processing toggle title is localized",
      background.contains("Toggle(AppLocalized(\"\(continuedToggleTitle)\"), isOn: $keepAlive.continuedProcessingPreferred)"))
check("both footnote descriptions are localized",
      background.contains("Text(AppLocalized(\"\(masterFooter)\"))")
      && background.contains("Text(AppLocalized(\"\(continuedFooter)\"))"))
check("this page has no unlocalized raw string literals",
      !background.contains("Text(\"") && !background.contains("Toggle(\""))

// The catalog itself: both keys present, `en` self-identical, and zh-Hans /
// zh-Hant marked `translated` with real CJK text. Anything less and the in-app
// language switch keeps showing English.
let catalogURL = root.appendingPathComponent("Localizable.xcstrings")
let catalogData = (try? Data(contentsOf: catalogURL)) ?? Data()
let catalog = (try? JSONSerialization.jsonObject(with: catalogData)) as? [String: Any]
let strings = catalog?["strings"] as? [String: Any] ?? [:]
check("the string catalog loads", catalog != nil && !strings.isEmpty)

func hanCount(_ text: String) -> Int {
    text.unicodeScalars.filter { (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }.count
}
for key in [masterFooter, continuedFooter] {
    let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
    check("catalog has an entry for: \(key.prefix(40))…", !localizations.isEmpty)
    for language in ["en", "zh-Hans", "zh-Hant"] {
        let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
        let value = unit?["value"] as? String ?? ""
        let state = unit?["state"] as? String ?? ""
        check("\(language) is translated: \(key.prefix(30))…", state == "translated" && !value.isEmpty)
        if language == "en" {
            check("en value equals the source key: \(key.prefix(30))…", value == key)
        } else {
            check("\(language) value is Chinese prose: \(key.prefix(30))…",
                  hanCount(value) >= 8 && !value.hasPrefix(key.prefix(12)))
        }
    }
}

check("background settings do not promise iOS will keep tasks alive",
      background.contains("subject to iOS background limits; iOS may still suspend or terminate the app")
      && background.contains("iOS still decides whether and how long the task may continue"))
check("enabling the master also enables its required Background Speak leg",
      manager.contains("if enhancedBackgroundEnabled && !backgroundSpeakEnabled {\n                backgroundSpeakEnabled = true")
      && manager.contains("var enhancedBackgroundEffective: Bool {\n        enhancedBackgroundEnabled && backgroundSpeakEnabled"))
check("the Settings page does not silently change the default background policy",
      !settings.contains("enhancedBackgroundEnabled = true")
      && !settings.contains("UserDefaults.standard.set(true, forKey: \"enhancedBackgroundExecution\")"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
