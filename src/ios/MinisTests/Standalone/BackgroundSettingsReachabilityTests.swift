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
let manager = source("Agent/Background/BackgroundKeepAliveManager.swift")

check("normal Settings list exposes Enhanced Background Execution",
      settings.components(separatedBy: "Text(AppLocalized(\"Enhanced Background Execution\"))").count - 1 == 1
      && settings.contains("EnhancedBackgroundSettingsView()"))
check("the background Settings destination remains available",
      settings.contains("case .background:\n                EnhancedBackgroundSettingsView()"))
check("the visible control toggles the existing master preference",
      background.contains("Toggle(AppLocalized(\"Enhanced Background Execution\"), isOn: $keepAlive.enhancedBackgroundEnabled)"))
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
