#!/usr/bin/env swift
// [R9-runtime-environment] Source-contract checks for Settings › Tools runtime
// destinations. No UIKit or simulator is required. These tests pin the shape
// of the fix; they do not claim that navigation eagerness was the only cause of
// the reported device hang.
//
// Run on a machine with Swift: swift R9RuntimeEnvironmentTests.swift

import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func source(_ path: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
}

func section(_ text: String, from start: String, to end: String) -> String {
    guard let s = text.range(of: start) else { return "" }
    if let e = text.range(of: end, range: s.upperBound..<text.endIndex) {
        return String(text[s.lowerBound..<e.lowerBound])
    }
    return String(text[s.lowerBound...])
}

var failures = 0
func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}

let tools = source("Views/Settings/ToolsSettingsView.swift")
let git = source("Views/ContentView/Sheets/GitWorkspaceView.swift")
let packages = source("Views/ContentView/Sheets/DevicePackagesView.swift")
let marketplace = source("Views/ContentView/Sheets/MarketplaceView.swift")
let fileBrowser = source("Views/Rootfs/FileBrowserView.swift")

check("Tools settings source loads", !tools.isEmpty)
check("Git workspace source loads", !git.isEmpty)
check("Device packages source loads", !packages.isEmpty)
check("Marketplace source loads", !marketplace.isEmpty)
check("Device file browser source loads", !fileBrowser.isEmpty)

// MARK: Route remains cheap until the sheet's content builder is entered

let toolsView = section(tools,
                        from: "struct ToolsSettingsView: View {",
                        to: "enum RuntimeEnvironmentDestination:")
let routeSheet = section(tools,
                         from: "struct RuntimeEnvironmentSheet: View {",
                         to: "extension AIChatViewModel {")
check("Tools view section was found", !toolsView.isEmpty)
check("separate route-sheet section was found", !routeSheet.isEmpty)
check("Tools Form routes only through lightweight buttons",
      toolsView.contains("runtimeDestinationRow(.terminal")
      && toolsView.contains("runtimeDestination = destination")
      && toolsView.contains(".sheet(item: $runtimeDestination)"))
for constructor in ["DeviceShellConsoleView()", "DeviceStatusView()", "MarketplaceView()",
                    "GitWorkspaceView(embedsNavigation: false)", "DevicePackagesView(embedsInNavigation: false)",
                    "FileBrowserView.deviceRoot(showsCloseButton: false)", "SystemChangesView()"] {
    check("route builder contains \(constructor)", routeSheet.contains(constructor))
    check("Tools view does not directly construct \(constructor)", !toolsView.contains(constructor))
}
check("sheet uses one shared Done close action", routeSheet.contains("Button(AppLocalized(\"Done\"))"))
check("Git Workspace avoids a nested navigation stack",
      routeSheet.contains("GitWorkspaceView(embedsNavigation: false)"))
check("Packages avoids a nested navigation stack",
      routeSheet.contains("DevicePackagesView(embedsInNavigation: false)"))
check("Device Files hides its own Close when hosted by the Done sheet",
      routeSheet.contains("FileBrowserView.deviceRoot(showsCloseButton: false)"))
check("deviceRoot exposes an opt-out Close argument",
      fileBrowser.contains("showsCloseButton: Bool = true")
      && fileBrowser.contains("static func deviceRoot(showsCloseButton: Bool = true)"))
check("File Browser Close button is conditional",
      fileBrowser.contains("if showsCloseButton {")
      && fileBrowser.contains("Button(AppLocalized(\"Close\"))"))

// MARK: Marketplace init must not start storage work

let marketplaceView = section(marketplace,
                              from: "struct MarketplaceView: View {",
                              to: "// MARK: - Shared rows")
let marketplaceHeader = section(marketplaceView,
                                from: "struct MarketplaceView: View {",
                                to: "    var body: some View {")
check("MarketplaceView declaration section was found", !marketplaceView.isEmpty)
check("MarketplaceView stored properties/init do not touch singleton stores",
      !marketplaceHeader.contains("MCPStore.shared")
      && !marketplaceHeader.contains("SkillStore.shared"))
check("Marketplace attaches both stores only after appearance",
      marketplaceView.contains(".onAppear {")
      && marketplaceView.contains("stores.loadMCP()")
      && marketplaceView.contains("stores.loadSkills()"))
check("MCP/Skills detail stores are lazy observer state, not eager observed singleton properties",
      !marketplace.contains("@ObservedObject private var mcpStore = MCPStore.shared")
      && !marketplace.contains("@ObservedObject private var skillStore = SkillStore.shared")
      && marketplace.contains("@StateObject private var stores = MarketplaceStoreObserver()"))

// MARK: Git repository rows must not construct StateObjects eagerly

check("Git Workspace has no eager NavigationLink(destination:) rows",
      !git.contains("NavigationLink(destination:"))
check("repository details are not in an eager link destination",
      git.contains("CompatValueNavigationLink(value: repo")
      && git.contains("destination: { GitRepositoryDetailView(repo: repo) }")
      && git.contains(".compatNavigationDestination(for: GitWorkspaceRepo.self)"))
let gitModel = section(git, from: "final class GitRepositoryModel: ObservableObject {", to: "struct GitRepositoryDetailView: View {")
check("GitRepositoryModel init does not synchronously probe git",
      gitModel.contains("@Published var gitInstalled = false")
      && !section(gitModel, from: "init(repo: GitWorkspaceRepo)", to: "var isBusy:")
          .contains("GitWorkspaceDisk.isGitInstalled"))
check("git-installed check occurs when detail refreshes after presentation",
      gitModel.contains("func refresh() {")
      && gitModel.contains("gitInstalled = GitWorkspaceDisk.isGitInstalled"))

// The other list-based destinations also keep detail construction in a
// trailing closure, so row refreshes cannot instantiate their StateObjects.
check("package list details have no eager destination overload",
      !packages.contains("NavigationLink(destination:"))
check("package detail links use trailing builders",
      packages.contains("DevicePackageDetailView(name: package.name, store: store)"))

// MARK: R8 marketplace paging contract remains manual

let loadMoreRow = section(marketplace,
                          from: "private var loadMoreRow: some View {",
                          to: "// MARK: Skills tab")
check("Load More row was found", !loadMoreRow.isEmpty)
check("Load More remains a manual button",
      loadMoreRow.contains("Button(AppLocalized(\"Load More\"))")
      && loadMoreRow.contains("mcpModel.loadMore()"))
check("Load More does not auto-page on appearance", !loadMoreRow.contains(".onAppear"))
check("Marketplace MCP and Skills detail links stay lazy",
      marketplace.contains("NavigationLink {\n                            MarketplaceMCPDetailView(server: server)")
      && marketplace.contains("NavigationLink {\n                            MarketplaceSkillDetailView(item: item)"))

// Key strings already used by the existing interface; no new l10n entry is
// introduced by this source change.
for key in ["Device Terminal", "Device Status", "Marketplace", "Git Workspace",
            "Packages", "Device Files", "System Changes", "Done", "Load More"] {
    check("key/string remains present: \(key)", tools.contains("\"\(key)\"")
          || marketplace.contains("\"\(key)\"")
          || git.contains("\"\(key)\"")
          || packages.contains("\"\(key)\""))
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
