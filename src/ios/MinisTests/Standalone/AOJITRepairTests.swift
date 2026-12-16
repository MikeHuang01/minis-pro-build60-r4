#!/usr/bin/env swift
// Execute the production apk script with a deterministic shim and isolated
// guest roots. No device packages, repository, or signed APKs are touched.
import Foundation

let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: ios.appendingPathComponent("Views/Rootfs/AOJITSettingsView.swift"), encoding: .utf8)
let begin = source.range(of: "private enum AOJITPackageRepair {")!.lowerBound
let end = source.range(of: "    static func run(spec:")!.lowerBound
let section = String(source[begin..<end])
let literalBegin = section.range(of: "static let script = #\"\"\"")!.upperBound
let literalEnd = section.range(of: "    \"\"\"#", range: literalBegin..<section.endIndex)!.lowerBound
let script = String(section[literalBegin..<literalEnd])

var failures = 0
func check(_ label: String, _ ok: Bool) {
    if ok { print("PASS \(label)") } else { print("FAIL \(label)"); failures += 1 }
}

let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("AOJITRepair-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: scratch) }
let bin = scratch.appendingPathComponent("bin", isDirectory: true)
try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
let mode = scratch.appendingPathComponent("mode")
let callLog = scratch.appendingPathComponent("calls")
try Data("normal".utf8).write(to: mode)
try Data().write(to: callLog)

let apk = #"""
#!/bin/sh
set -eu
root=$AOJIT_TEST_ROOT; world="$root/etc/apk/world"; db="$root/lib/apk/db/installed"
state=$(cat "$AOJIT_TEST_MODE"); args="$*"
package=${AOJIT_TEST_PACKAGE:-python3}; pinned=${AOJIT_TEST_PINNED:-3.12.15-r0}; version=${AOJIT_TEST_VERSION:-3.12.16-r0}
dependency=${AOJIT_TEST_DEPENDENCY:-ca-certificates}; depVersion=${AOJIT_TEST_DEP_VERSION:-20241121-r0}
printf '%s\n' "$args" >> "$AOJIT_TEST_CALLS"
if [ "$1" = update ]; then
  cache=""; while [ $# -gt 0 ]; do if [ "$1" = --cache-dir ]; then shift; cache=$1; fi; shift; done
  mkdir -p "$cache"; printf 'signed-index\n' > "$cache/APKINDEX.fake.tar.gz"; exit 0
fi
if [ "$1" = cache ]; then
  shift; cache=""; while [ $# -gt 0 ]; do if [ "$1" = --cache-dir ]; then shift; cache=$1; fi; shift; done
  mkdir -p "$cache"
  for item in "$package-$version" "$dependency-$depVersion"; do
    printf 'signed-package\n' > "$cache/$item.deadbeef.apk"
  done
  exit 0
fi
if [ "$1" = info ]; then exit 0; fi
if [ "$state" = unpinned ] && printf '%s' "$args" | grep -q -- "$package=$pinned"; then
  printf 'ERROR: unable to select packages:\n  %s-%s:\n    not found in repository index\n' "$package" "$pinned"
  exit 1
fi
case "$args" in
  *"$package=$pinned"*)
    printf 'ERROR: unable to select packages:\n  %s-%s:\n    breaks: world[%s=%s]\n' "$package" "$version" "$package" "$pinned"; exit 1;;
esac
case "$state:$args" in locked:*) printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"; exit 0;; esac
if [ "$state" = dependency ] && ! printf '%s' "$args" | grep -q -- '--no-network'; then
  printf '(1/2) Installing %s (%s)\r\n(2/2) Installing %s (%s)\r\nOK: 2 packages\r\n' "$dependency" "$depVersion" "$package" "$version"; exit 0
fi
if [ "$state" = drift ] && printf '%s' "$args" | grep -q -- '--no-network' && printf '%s' "$args" | grep -q -- '--simulate'; then
  echo changed=1 >> "$world"; printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"; exit 0
fi
case "$args" in
  *--no-network*)
    cache=""; while [ $# -gt 0 ]; do if [ "$1" = --cache-dir ]; then shift; cache=$1; fi; shift; done
    test -f "$cache/$package-$version.deadbeef.apk" || exit 3
    if [ "$state" = dependency ]; then test -f "$cache/$dependency-$depVersion.deadbeef.apk" || exit 3; fi
    if ! printf '%s' "$args" | grep -q -- '--simulate'; then
       if [ "$state" = dependency ]; then printf '\nP:%s\nV:%s\n' "$dependency" "$depVersion" >> "$db"; fi
      printf '\nP:%s\nV:%s\n' "$package" "$version" >> "$db"
      printf '%s=%s\n' "$package" "$version" >> "$world"
    fi
     if [ "$state" = dependency ]; then printf '(1/2) Installing %s (%s)\r\n(2/2) Installing %s (%s)\r\nOK: 2 packages\r\n' "$dependency" "$depVersion" "$package" "$version"; else printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"; fi; exit 0;;
esac
printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"
"""#
func writeExecutable(_ name: String, _ content: String) throws {
    let url = bin.appendingPathComponent(name)
    try content.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}
try writeExecutable("apk", apk)
try writeExecutable("sha256sum", "#!/bin/sh\nexec /usr/bin/shasum -a 256 \"$@\"\n")

func run(root: URL, state value: String, spec: String, candidate: String = "", fingerprint: String = "") throws -> (Int32, String) {
    try value.write(to: mode, atomically: true, encoding: .utf8)
    let wrapper = scratch.appendingPathComponent("run.sh")
    let arguments = "set -- '\(spec)' '\(candidate)' '\(fingerprint)' '\(root.path)'\n"
    try ("#!/bin/sh\nset -eu\n" + arguments + script + "\n").write(to: wrapper, atomically: true, encoding: .utf8)
    let task = Process(); task.executableURL = URL(fileURLWithPath: "/bin/sh"); task.arguments = [wrapper.path]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = bin.path + ":/usr/bin:/bin"
    env["AOJIT_TEST_ROOT"] = root.path; env["AOJIT_TEST_MODE"] = mode.path; env["AOJIT_TEST_CALLS"] = callLog.path
    let parts = spec.split(separator: "=", maxSplits: 1).map(String.init)
    env["AOJIT_TEST_PACKAGE"] = parts.first ?? "python3"
    env["AOJIT_TEST_PINNED"] = parts.count > 1 ? parts[1] : ""
    let defaultVersion = (parts.first == "nodejs") ? "22.23.5-r0" : "3.12.16-r0"
    env["AOJIT_TEST_VERSION"] = candidate.isEmpty ? defaultVersion : candidate
    env["AOJIT_TEST_DEPENDENCY"] = "ca-certificates"
    env["AOJIT_TEST_DEP_VERSION"] = "20241121-r0"
    task.environment = env
    let pipe = Pipe(); task.standardOutput = pipe; task.standardError = pipe
    try task.run(); let output = pipe.fileHandleForReading.readDataToEndOfFile(); task.waitUntilExit()
    return (task.terminationStatus, String(decoding: output, as: UTF8.self))
}

func freshRoot(_ name: String, world text: String = "busybox\n") throws -> URL {
    let root = scratch.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("etc/apk"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("lib/apk/db"), withIntermediateDirectories: true)
    try text.write(to: root.appendingPathComponent("etc/apk/world"), atomically: true, encoding: .utf8)
    try "P:apk-tools\nV:2.14.4-r0\n".write(to: root.appendingPathComponent("lib/apk/db/installed"), atomically: true, encoding: .utf8)
    return root
}

func candidateAndInstall(_ package: String, _ pinned: String, _ available: String) throws -> String {
    let root = try freshRoot("\(package)-root")
    let (discover, output) = try run(root: root, state: "normal", spec: "\(package)=\(pinned)")
    check("\(package) exact \(pinned) conflict surfaces candidate \(available)", discover == 26 && output.contains("AOJIT-CANDIDATE \(available)"))
    let fingerprint = output.split(whereSeparator: \.isNewline).last?.split(separator: " ").last.map(String.init) ?? ""
    let (install, installed) = try run(root: root, state: "normal", spec: "\(package)=\(pinned)", candidate: available, fingerprint: fingerprint)
    let db = try String(contentsOf: root.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
    check("\(package)=\(available) approved install uses checksum-named APK cache", install == 0 && installed.contains("AOJIT-INSTALLED \(package)=\(available)") && db.contains("P:\(package)\nV:\(available)"))
    return fingerprint
}

print("▶️ Exact and compatible package scenarios")
_ = try candidateAndInstall("python3", "3.12.15-r0", "3.12.16-r0")
_ = try candidateAndInstall("nodejs", "22.23.2-r0", "22.23.5-r0")
let missingRoot = try freshRoot("missing-exact-root")
let (missingCode, missingOutput) = try run(root: missingRoot, state: "unpinned", spec: "python3=3.12.15-r0")
let missingFingerprint = missingOutput.split(whereSeparator: \.isNewline).last?.split(separator: " ").last.map(String.init) ?? ""
let missingDBBeforeApproval = try String(contentsOf: missingRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("missing exact repo version proposes a same-series candidate without modifying the installed DB",
      missingCode == 26 && missingOutput.contains("AOJIT-CANDIDATE 3.12.16-r0") && missingDBBeforeApproval == "P:apk-tools\nV:2.14.4-r0\n")
let (missingInstallCode, missingInstallOutput) = try run(root: missingRoot, state: "normal", spec: "python3=3.12.15-r0", candidate: "3.12.16-r0", fingerprint: missingFingerprint)
check("compatible candidate is installed only after explicit approval and plan fingerprint", missingInstallCode == 0 && missingInstallOutput.contains("AOJIT-INSTALLED python3=3.12.16-r0"))

print("▶️ Constraint, dependency and concurrent-change protection")
let installedRoot = try freshRoot("installed-root")
let installedDB = installedRoot.appendingPathComponent("lib/apk/db/installed")
let installedRecords = "P:apk-tools\nV:2.14.4-r0\n\nP:python3\nV:3.12.16-r0\n"
try installedRecords.write(to: installedDB, atomically: true, encoding: .utf8)
let callsBeforeInstalled = try String(contentsOf: callLog, encoding: .utf8)
let (installedCode, _) = try run(root: installedRoot, state: "normal", spec: "python3=3.12.15-r0")
let installedDBAfter = try String(contentsOf: installedDB, encoding: .utf8)
let callsAfterInstalled = try String(contentsOf: callLog, encoding: .utf8)
check("installed package refuses replacement before invoking apk",
      installedCode == 21
      && installedDBAfter == installedRecords
      && callsAfterInstalled == callsBeforeInstalled)
let lockedRoot = try freshRoot("locked-root", world: "busybox\npython3<3.12.17\n")
let (lockedCode, _) = try run(root: lockedRoot, state: "normal", spec: "python3=3.12.15-r0")
check("pre-existing world range refuses without mutation", lockedCode == 22)
let dependentRoot = try freshRoot("dependency-root")
let (dependencyCode, dependencyOutput) = try run(root: dependentRoot, state: "dependency", spec: "python3=3.12.15-r0")
check("new dependency is reported in separately confirmed candidate plan", dependencyCode == 26 && dependencyOutput.contains("AOJIT-CANDIDATE 3.12.16-r0 2 "))
let dependencyFingerprint = dependencyOutput.split(whereSeparator: \.isNewline).last?.split(separator: " ").last.map(String.init) ?? ""
let (dependencyInstallCode, dependencyInstallOutput) = try run(root: dependentRoot, state: "dependency", spec: "python3=3.12.15-r0", candidate: "3.12.16-r0", fingerprint: dependencyFingerprint)
let dependencyDB = try String(contentsOf: dependentRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("approved dependency plan downloads checksum-named dependencies and verifies both records", dependencyInstallCode == 0 && dependencyInstallOutput.contains("AOJIT-INSTALLED python3=3.12.16-r0") && dependencyDB.contains("P:ca-certificates") && dependencyDB.contains("P:python3"))
let driftRoot = try freshRoot("drift-root")
let (previewCode, previewOutput) = try run(root: driftRoot, state: "normal", spec: "python3=3.12.15-r0")
let previewHash = previewOutput.split(whereSeparator: \.isNewline).last?.split(separator: " ").last.map(String.init) ?? ""
let (driftCode, _) = try run(root: driftRoot, state: "drift", spec: "python3=3.12.15-r0", candidate: "3.12.16-r0", fingerprint: previewHash)
let driftDB = try String(contentsOf: driftRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("world changed after approval prevents installation", previewCode == 26 && driftCode == 27 && !driftDB.contains("P:python3"))

print("▶️ Wiring and guarantee boundaries")
let packageName = AOJITPackageProbe.packageName(from: "python3=3.12.15-r0")
let installedVersions = AOJITPackageProbe.installedVersions(in: "P:apk-tools\nV:2.14.4-r0\n\nP:python3\nV:3.12.16-r0\n\nP:nodejs\nV:22.23.5-r0\n")
check("installed APK records retain package names and exact versions",
      packageName == "python3" && installedVersions["python3"] == "3.12.16-r0"
      && installedVersions["nodejs"] == "22.23.5-r0")
check("orphaned APK versions do not create installed package state",
      AOJITPackageProbe.installedVersions(in: "V:unknown\n") == [:])
let modelStart = source.range(of: "final class AOJITSettingsModel:")!.lowerBound
let viewStart = source.range(of: "struct AOJITSettingsSection: View {")!.lowerBound
let view = String(source[viewStart...])
check("one shared operation gate spans RootFS page instances", source[modelStart...viewStart].contains("static let shared = AOJITSettingsModel()") && view.contains("@StateObject private var model = AOJITSettingsModel.shared"))
check("candidate confirmation is explicit", view.contains("pendingCandidate = nil") && view.contains("model.fix(image, compatible: candidate)"))
let eligibilityStart = view.range(of: "private func needsFix(_ image: AOJITImage) -> Bool {")!.lowerBound
let eligibilityEnd = view.range(of: "    @ViewBuilder", range: eligibilityStart..<view.endIndex)!.lowerBound
let eligibility = String(view[eligibilityStart..<eligibilityEnd])
check("installed family/mismatch states do not offer invalid package installs",
      view.contains("if image.apkSpec != nil, needsFix(image)")
       && eligibility.contains("case .notInstalled: return true")
       && eligibility.contains("default: return false")
       && eligibility.contains("installedPackageVersions[AOJITPackageProbe.packageName(from: spec)] == nil")
       && !view.contains("Install \\(image.build.package) for full speed")
      && view.contains("if let candidate = model.candidate, case .notInstalled = state"))
check("family state retains partial AOJIT semantics",
      view.contains("case .family: badge(\"Partial\", color: .blue)")
      && view.contains("code unchanged since \\(image.build.package) runs from the image, the rest is emulated."))
check("scripts never blindly remove packages or claim full rollback", !script.contains("apk del") && script.contains("Keep the real guest world and installed database in the solver"))
check("Swift script source contains no legacy bogus escaped assertions", !source.contains("shellSection"))
if failures > 0 { exit(1) }
print("AOJITRepairTests passed")
