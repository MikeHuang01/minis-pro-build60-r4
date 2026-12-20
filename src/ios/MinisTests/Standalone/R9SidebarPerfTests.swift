#!/usr/bin/env swift
// [T-r9-sidebar-perf] Source contract for the bounded sidebar render window,
// memoized list identity, and removal of body-triggered @State feedback.
//
// Run: swift R9SidebarPerfTests.swift (macOS only; this task does not run Swift).
import Foundation

let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ rel: String) -> String {
    (try? String(contentsOf: ios.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}
var failures = 0
func check(_ label: String, _ ok: Bool) {
    print(ok ? "  ✅ \(label)" : "  ❌ \(label)")
    if !ok { failures += 1 }
}

let content = source("Views/ContentView/ContentView.swift")
let grouping = source("Views/ContentView/ContentView+SidebarGrouping.swift")
let groups = source("Views/ContentView/Sidebar/SidebarGroups.swift")
let list = source("Views/ContentView/ContentView+SessionList.swift")
let tracer = source("Views/ContentView/Sidebar/SidebarIdentityTracer.swift")

print("▶️ R9 sidebar render bounds")
check("ordinary sidebar uses a bounded, explicit 100-row render window",
      content.contains("static let sidebarSessionPageSize = 100")
      && grouping.contains("var remaining = max(0, sidebarVisibleSessionLimit)"))
check("overflow is exposed through Show more in both List layouts",
      list.components(separatedBy: "sidebarShowMoreRow(group.hiddenSidebarCount)").count - 1 == 2
      && list.contains("sidebarVisibleSessionLimit += Self.sidebarSessionPageSize"))
check("search results keep their existing per-folder page behavior and bypass global clipping",
      grouping.contains("guard !searchResultsActive, !isSelecting else { return fullGroups }")
      && grouping.contains("if searchResultsActive {\n                let page = Self.searchFolderPage"))
check("selection/search source data is not truncated by the renderer",
      grouping.contains("guard !searchResultsActive, !isSelecting else { return fullGroups }")
      && grouping.contains("let groups = groupedSessionIDs(displaySessions)"))
check("render window preserves group order and emits hidden count",
      grouping.contains("output[i].ids = Array(all.prefix(shown))")
      && grouping.contains("output[lastRenderableGroup].hiddenSidebarCount = totalHidden"))

print("▶️ R9 pass and allocation controls")
check("memo key stores a compact count/revision rather than a freshly mapped key array",
      groups.contains("let sessions: SidebarSessionListRevision")
      && grouping.contains("sessions: sidebarGroupsMemo.sessionListRevision(for: sessions)")
      && !grouping.contains("sessions: list.map"))
check("session-list snapshot is reused for stable storage and invalidated on refresh",
      groups.contains("if sessionKeys.count == sessions.count, storage == sessionStorage")
      && content.contains("sidebarGroupsMemo.invalidateSessionList()"))
check("grouping no longer schedules an @State write for running IDs",
      !content.contains("@State private var runningSessionIds")
      && !content.contains("DispatchQueue.main.async { runningSessionIds = ids }")
      && grouping.contains("sidebarGroupsMemo.runningSessionIds = activeIds"))
check("row busy state reads the memo instead of rebuilding the tracker union per row",
      content.contains("sidebarGroupsMemo.runningSessionIds.contains(id)"))
check("existing identity breadcrumb remains counts-only and does not flatten rows in Release",
      tracer.contains("groups.reduce(0) { $0 + $1.ids.count }")
      && !tracer.components(separatedBy: "enum SidebarStructureCrumb").last!.contains("flatMap"))

print(failures == 0 ? "✅ ALL PASSED" : "❌ \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
