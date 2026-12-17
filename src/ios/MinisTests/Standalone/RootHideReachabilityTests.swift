#!/usr/bin/env swift
// Deterministic source contract for RootHide's active Documents resolver.
// Run: swift RootHideReachabilityTests.swift
import Foundation

let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let rootfs = try String(contentsOf: ios.appendingPathComponent("iSH/RootfsManager.swift"), encoding: .utf8)
let view = try String(contentsOf: ios.appendingPathComponent("Views/Rootfs/RootfsManagementView.swift"), encoding: .utf8)

var failures = 0
func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}

func normalizedRootHideDocuments(_ resolvedPath: String) -> String? {
    var path = URL(fileURLWithPath: resolvedPath, isDirectory: true).standardizedFileURL.path
    for prefix in ["/rootfs/private/", "/private/"] where path.hasPrefix(prefix) {
        path = String(path.dropFirst(prefix.count - 1))
        break
    }
    let shapes = [
        #"^/var/mobile/Containers/Shared/AppGroup/\.jbroot-[A-Za-z0-9_-]+/var/mobile/Documents$"#,
        #"^/var/containers/Bundle/Application/\.jbroot-[A-Za-z0-9_-]+/var/mobile/Documents$"#
    ]
    return shapes.contains(where: { path.range(of: $0, options: .regularExpression) != nil }) ? path : nil
}

let activeDevicePath = "/var/containers/Bundle/Application/.jbroot-07E07C4907A52050/var/mobile/Documents"
check("accepts reported RootHide Bundle/Application real path",
      normalizedRootHideDocuments(activeDevicePath) == activeDevicePath)
check("accepts RootHide Bundle/Application under fakefs /rootfs/private alias",
      normalizedRootHideDocuments("/rootfs/private" + activeDevicePath) == activeDevicePath)
check("accepts existing RootHide AppGroup layout",
      normalizedRootHideDocuments("/var/mobile/Containers/Shared/AppGroup/.jbroot-A1_B-9/var/mobile/Documents") != nil)
check("accepts existing RootHide AppGroup layout under /private alias",
      normalizedRootHideDocuments("/private/var/mobile/Containers/Shared/AppGroup/.jbroot-A1_B-9/var/mobile/Documents") != nil)
for rejected in [
    "/var/mobile/Documents",
    "/private/var/mobile/Documents",
    "/var/containers/Bundle/Application/.jbroot-not-valid!/var/mobile/Documents",
    "/var/containers/Bundle/Application/random/.jbroot-A1/var/mobile/Documents",
    "/var/containers/Bundle/Application/.jbroot-A1/var/mobile/Documents/child",
    "/var/mobile/Containers/Data/Application/.jbroot-A1/var/mobile/Documents"
] {
    check("rejects noncanonical or arbitrary path: \(rejected)", normalizedRootHideDocuments(rejected) == nil)
}

check("production resolves app-visible Documents then validates its real path shape",
      rootfs.contains("active.resolvingSymlinksInPath().standardizedFileURL")
        && rootfs.contains("rootHideDocumentsPath(fromResolvedPath: resolved.path)")
        && rootfs.contains("isRealDirectory(URL(fileURLWithPath: path, isDirectory: true))"))
check("production explicitly recognizes Bundle/Application and AppGroup jbroot layouts",
      rootfs.contains("^/var/containers/Bundle/Application/\\.jbroot-")
        && rootfs.contains("^/var/mobile/Containers/Shared/AppGroup/\\.jbroot-"))
check("all RootHide Documents MinisDev states remain read-only with no removal UI or API",
      !view.contains("removeLegacyRootHideMinisDev")
        && !view.contains("showLegacyRootHideRemovalConfirmation")
        && !view.contains("removeHiddenRootHideMinisDev")
        && !view.contains("showHiddenRootHideRemovalConfirmation")
        && !rootfs.contains("removeRootHideMinisDev")
        && !rootfs.contains("removeMinisDevRootHideDocuments")
        && view.contains("minisDevHasLegacyRootHideCopy"))
check("Files importer and URL download stay disabled unless RootHide state is resolved",
      view.contains("!viewModel.isRootHideTargetResolved || viewModel.isBlockedByExistingRootHideCopy")
        && view.contains("viewModel.isBlockedByExistingRootHideCopy\n                              || viewModel.minisDevDownloadURL"))
check("both legacy and marker-managed RootHide copies block Files and URL deployment",
      view.contains("case .installed, .legacy, .conflict, .unavailable: return true")
        && view.contains("if case .installed = minisDevRootHideState { return true }")
        && view.contains("if case .legacy = minisDevRootHideState { return true }")
        && view.contains("case .installed, .legacy:")
        && view.contains("func importMinisDevArchive(from url: URL)")
        && view.contains("func downloadMinisDevFromURL()")
        && view.contains("if let reason = minisDevDeploymentUnavailableReason"))
check("device-shell download resolver and generated v2 resolver support Bundle/Application jbroot",
      rootfs.components(separatedBy: "/var/containers/Bundle/Application/.jbroot-*/var/mobile/Documents").count >= 5
        && rootfs.contains("/var/(?:mobile/Containers/Shared/AppGroup|containers/Bundle/Application)/\\.jbroot-"))
check("RootHide Downloads is still checked as a non-symlink writable directory",
      rootfs.contains("hidden Downloads is a symlink")
        && rootfs.contains("test ! -L ")
        && rootfs.contains("test -w "))
check("managed RootHide removal is not offered; canonical RootFS removal remains",
      !view.contains("Remove RootHide Documents Copy")
        && view.contains("Remove MinisDev Environment")
        && rootfs.contains("static func remove() throws"))

if failures > 0 { exit(1) }
print("RootHideReachabilityTests passed")
