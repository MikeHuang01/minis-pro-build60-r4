#!/usr/bin/env swift
// [T-skill-settings-navigation-invariant] The supplied recording shows a
// native Settings List row selected before a horizontal push to the Skills
// List. Pin stable identities and a common full-width target for the Agent
// Runtime NavigationLinks, and keep newly added rows from moving Skills' list
// position. The frame/layout observations below belong in review notes rather
// than source assertions; animated UIKit/SwiftUI behavior still needs a device.
//
// Run: swift SkillSettingsNavigationInvariantTests.swift
import Foundation

let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ relativePath: String) -> String {
    (try? String(contentsOf: iosRoot.appendingPathComponent(relativePath), encoding: .utf8)) ?? ""
}
func section(_ text: String, from start: String, to end: String) -> String? {
    guard let startRange = text.range(of: start),
          let endRange = text.range(of: end, range: startRange.upperBound..<text.endIndex) else { return nil }
    return String(text[startRange.lowerBound..<endRange.lowerBound])
}
var failures = 0
func check(_ label: String, _ condition: Bool) {
    print(condition ? "PASS \(label)" : "FAIL \(label)")
    if !condition { failures += 1 }
}

let settings = source("Views/Settings/SettingsSheet.swift")
let skills = source("Views/Skills/SkillsManagementView.swift")

print("[1] Agent Runtime row stability and tap targets")
let agentSection = section(settings, from: "private var agentSection: some View {", to: "private var storageSection: some View {") ?? ""
let stableAgentIDs = [
    "settings.agent.tools", "settings.agent.subagents", "settings.agent.skills",
    "settings.agent.soul", "settings.agent.memory", "settings.agent.mcp",
    "settings.agent.environmentVariables", "settings.agent.enhancedBackground",
]
let idPositions = stableAgentIDs.compactMap { agentSection.range(of: ".id(\"\($0)\")")?.lowerBound }
check("every Agent Runtime NavigationLink has an explicit stable identity",
      stableAgentIDs.count == 8 && idPositions.count == stableAgentIDs.count)
check("Agent Runtime identities follow the visual row order",
      idPositions.elementsEqual(idPositions.sorted { $0 < $1 }))
let links = agentSection.components(separatedBy: "NavigationLink {").dropFirst()
check("all Agent Runtime NavigationLinks have a shared full-width rectangular hit area",
      links.count == 8 && links.allSatisfy {
          $0.contains(".frame(maxWidth: .infinity, alignment: .leading)")
          && $0.contains(".contentShape(Rectangle())")
      })
let skillsID = agentSection.range(of: ".id(\"settings.agent.skills\")")
let addedBackgroundID = agentSection.range(of: ".id(\"settings.agent.enhancedBackground\")")
check("the new Background row follows Skills, preserving existing row positions",
      skillsID != nil && addedBackgroundID != nil && skillsID!.lowerBound < addedBackgroundID!.lowerBound)

print("\n[2] Normal and deep-link routes still reach the same Skills page")
let skillRow = section(agentSection,
                       from: "NavigationLink {\n                LazyDestination {\n                    SkillsManagementView()\n                }\n            } label: {",
                       to: "            .id(\"settings.agent.skills\")") ?? ""
let destination = section(settings,
                           from: "fileprivate func settingsDestination(_ dest: SettingsDestination)",
                           to: "private var providersSection: some View {") ?? ""
let pendingRoute = section(settings,
                            from: "private func applyPendingDeepLink() {",
                            to: "fileprivate static func makeFeedbackEmailURL()") ?? ""
check("the visible Skills row keeps its label/icon and uses the stable identity",
      skillRow.contains("Text(\"Skills\")")
      && skillRow.contains("SettingsRowIcon(symbol: \"puzzlepiece.extension\"")
      && agentSection.contains(".id(\"settings.agent.skills\")"))
check("the .skills Settings destination builds SkillsManagementView",
      destination.contains("case .skills:\n                SkillsManagementView()"))
check("a Skills deep link appends SettingsDestination.skills",
      pendingRoute.contains("case .skills:\n            navPath.append(SettingsDestination.skills)"))

print("\n[3] Skills List and searchable navigation geometry")
let skillsRoot = section(skills, from: "struct SkillsManagementView: View {", to: "private func forceSyncAllSkills()") ?? ""
check("the Settings destination uses a native inset-grouped List",
      skillsRoot.contains("        List {") && skillsRoot.contains(".compatInsetGroupedList()"))
check("search remains in the navigation-bar drawer",
      skillsRoot.contains(".navigationTitle(LKey(\"Skills\"))")
      && skillsRoot.contains(".compatSearchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .always)"))
let titlePosition = skillsRoot.range(of: ".navigationTitle(LKey(\"Skills\"))")?.lowerBound
let inlineModePosition = skillsRoot.range(of: ".navigationBarTitleDisplayMode(.inline)")?.lowerBound
let searchablePosition = skillsRoot.range(of: ".compatSearchable(text: $searchQuery")?.lowerBound
check("Skills fixes the title bar to inline before searchable is attached",
      titlePosition != nil && inlineModePosition != nil && searchablePosition != nil
      && titlePosition! < inlineModePosition! && inlineModePosition! < searchablePosition!)
check("the Settings Skills root is not wrapped in another NavigationStack/View",
      !skillsRoot.contains("NavigationStack") && !skillsRoot.contains("NavigationView")
      && !skillsRoot.contains("CompatNavigationStack"))
check("only explicit import/browser actions add presentations to Skills",
      skillsRoot.contains(".sheet(isPresented: $showImportSheet)")
      && skillsRoot.contains(".fullScreenCover(isPresented: $showSkillsBrowser"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
