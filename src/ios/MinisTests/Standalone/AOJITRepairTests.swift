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
func between(_ text: String, _ start: String, _ end: String) -> String {
    guard let s = text.range(of: start),
          let e = text.range(of: end, range: s.upperBound..<text.endIndex) else { return "" }
    return String(text[s.upperBound..<e.lowerBound])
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
opt_value() {
  want=$1; shift; prev=""
  for item in "$@"; do
    if [ "$prev" = "$want" ]; then printf '%s' "$item"; return 0; fi
    prev=$item
  done
  return 1
}
cache=$(opt_value --cache-dir "$@" || true)
printf '%s\n' "$args" >> "$AOJIT_TEST_CALLS"
if [ "$1" = update ]; then
  mkdir -p "$cache"; printf 'signed-index\n' > "$cache/APKINDEX.fake.tar.gz"
  printf '\n' >> "$db"
  exit 0
fi
if [ "$1" = fetch ]; then
  last_arg=""; for item do last_arg=$item; done
  case "$last_arg" in *=*) echo "$last_arg: unable to select package (or its dependencies)" >&2; exit 1 ;; esac
  [ "$state" != fetch-fail ] || { echo "simulated fetch failure" >&2; exit 1; }
  out=$(opt_value --output "$@" || true); [ -n "$out" ] || out=$(opt_value -o "$@" || true)
  [ -n "$out" ] || out="."
  mkdir -p "$out"
  printf 'signed-package\n' > "$out/$package-$version.deadbeef.apk"
  # --recursive brings the dependency unless state=nodeps (the old broken
  # cache-download behavior, kept so the offline gate fails loudly on it).
  if [ "$state" != nodeps ]; then
    printf 'signed-package\n' > "$out/$dependency-$depVersion.deadbeef.apk"
  fi
  if [ "$state" = index-change ]; then printf 'rewritten-index\n' > "$cache/APKINDEX.fake.tar.gz"; fi
  if [ "$state" = world-drift ]; then printf 'concurrent=1\n' >> "$world"; fi
  if [ "$state" = db-drift ]; then printf '\nP:concurrent\nV:1.0-r0\n' >> "$db"; fi
  exit 0
fi
if [ "$1" = info ]; then exit 0; fi
if [ "$1" = add ]; then
  last_arg=""; for item do last_arg=$item; done
  if printf '%s' "$args" | grep -q -- '--simulate'; then
    if [ "$state" = unpinned ] && [ "$last_arg" = "$package=$pinned" ]; then
      printf 'ERROR: unable to select packages:\n  %s-%s:\n    not found in repository index\n' "$package" "$pinned"
      exit 1
    fi
    if [ "$last_arg" = "$package=$pinned" ] && [ "$pinned" != "$version" ]; then
      printf 'ERROR: unable to select packages:\n  %s-%s:\n    breaks: world[%s=%s]\n' "$package" "$version" "$package" "$pinned"
      exit 1
    fi
    # apk-tools 2.14 commit.c prints "masked in: --no-network" when a package
    # is not in the cache: --no-network removes network repos from
    # available_repos. A fresh private cache is empty before fetch, so an
    # offline plan before fetch must fail (the R10 Python/Node error).
    if printf '%s' "$args" | grep -q -- '--no-network'; then
      missing=""
      [ -f "$cache/$package-$version.deadbeef.apk" ] || missing="$package"
      if [ "$state" = dependency ] || [ "$state" = nodeps ]; then
        [ -f "$cache/$dependency-$depVersion.deadbeef.apk" ] || missing=${missing:-$dependency}
      fi
      if [ -n "$missing" ]; then
        printf 'ERROR: unable to select packages:\n  %s (no such package):\n    required by: masked in: --no-network\n' "$missing"
        exit 1
      fi
    fi
    if [ "$state" = plan-drift ] && [ -f "$cache/$package-$version.deadbeef.apk" ]; then
      printf '(1/1) Installing %s (3.12.17-r0)\nOK: 1 packages\n' "$package"; exit 0
    fi
    if [ "$state" = dependency ]; then
      printf '(1/2) Installing %s (%s)\r\n(2/2) Installing %s (%s)\r\nOK: 2 packages\r\n' "$dependency" "$depVersion" "$package" "$version"; exit 0
    fi
    printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"; exit 0
  fi
  # Fallback: official online apk add resolves and commits package/dependency.
  if ! printf '%s' "$args" | grep -q -- '--no-network'; then
    [ "$state" != online-fail ] || { echo "simulated online failure" >&2; exit 1; }
    if [ "$state" = dependency ] || [ "$state" = nodeps ]; then printf '\nP:%s\nV:%s\n' "$dependency" "$depVersion" >> "$db"; fi
    printf '\nP:%s\nV:%s\n' "$package" "$version" >> "$db"
    printf '%s=%s\n' "$package" "$version" >> "$world"
    if [ "$state" = dependency ] || [ "$state" = nodeps ]; then printf '(1/2) Installing %s (%s)\r\n(2/2) Installing %s (%s)\r\nOK: 2 packages\r\n' "$dependency" "$depVersion" "$package" "$version"; else printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"; fi
    exit 0
  fi
  # The final transaction stays strictly offline. apk fetch only populates
  # the private cache when given --output/-o; --cache-dir alone is not an
  # output directory in apk-tools (app_fetch.c defaults to AT_FDCWD).
  if printf '%s' "$args" | grep -q -- '--no-network'; then
    [ "$state" != online-fail ] || { echo "simulated offline commit failure" >&2; exit 1; }
    test -f "$cache/$package-$version.deadbeef.apk" || { echo "ERROR: $package: masked in: --no-network" >&2; exit 3; }
    if [ "$state" = dependency ]; then
      test -f "$cache/$dependency-$depVersion.deadbeef.apk" || { echo "ERROR: $dependency: masked in: --no-network" >&2; exit 3; }
    fi
    if [ "$state" = dependency ]; then printf '\nP:%s\nV:%s\n' "$dependency" "$depVersion" >> "$db"; fi
    printf '\nP:%s\nV:%s\n' "$package" "$version" >> "$db"
    printf '%s=%s\n' "$package" "$version" >> "$world"
    if [ "$state" = dependency ]; then printf '(1/2) Installing %s (%s)\r\n(2/2) Installing %s (%s)\r\nOK: 2 packages\r\n' "$dependency" "$depVersion" "$package" "$version"; else printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"; fi
    exit 0
  fi
fi
printf '(1/1) Installing %s (%s)\nOK: 1 packages\n' "$package" "$version"
"""#
func writeExecutable(_ name: String, _ content: String) throws {
    let url = bin.appendingPathComponent(name)
    try content.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}
try writeExecutable("apk", apk)
try writeExecutable("sha256sum", "#!/bin/sh\nexec /usr/bin/shasum -a 256 \"$@\"\n")

func run(root: URL, state value: String, spec: String,
         versionOverride: String? = nil) throws -> (Int32, String) {
    try value.write(to: mode, atomically: true, encoding: .utf8)
    let wrapper = scratch.appendingPathComponent("run.sh")
    let arguments = "set -- '\(spec)' '\(root.path)'\n"
    try ("#!/bin/sh\nset -eu\n" + arguments + script + "\n").write(to: wrapper, atomically: true, encoding: .utf8)
    let task = Process(); task.executableURL = URL(fileURLWithPath: "/bin/sh"); task.arguments = [wrapper.path]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = bin.path + ":/usr/bin:/bin"
    env["AOJIT_TEST_ROOT"] = root.path; env["AOJIT_TEST_MODE"] = mode.path; env["AOJIT_TEST_CALLS"] = callLog.path
    let parts = spec.split(separator: "=", maxSplits: 1).map(String.init)
    env["AOJIT_TEST_PACKAGE"] = parts.first ?? "python3"
    env["AOJIT_TEST_PINNED"] = parts.count > 1 ? parts[1] : ""
    let defaultVersion: String
    switch parts.first {
    case "nodejs": defaultVersion = "22.23.5-r0"
    case "openssh-client-default", "openssh-client-common": defaultVersion = "9.9_p2-r1"
    default: defaultVersion = "3.12.16-r0"
    }
    env["AOJIT_TEST_VERSION"] = versionOverride ?? defaultVersion
    env["AOJIT_TEST_DEPENDENCY"] = "ca-certificates"
    env["AOJIT_TEST_DEP_VERSION"] = "20241121-r0"
    task.environment = env
    let pipe = Pipe(); task.standardOutput = pipe; task.standardError = pipe
    // `apk fetch` without --output writes to the current directory (real
    // apk-tools behavior). Keep that directory inside the scratch tree so a
    // regression never litters the checkout and the private cache stays empty.
    let runCWD = scratch.appendingPathComponent("cwd", isDirectory: true)
    try FileManager.default.createDirectory(at: runCWD, withIntermediateDirectories: true)
    task.currentDirectoryURL = runCWD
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

func autoInstallSameSeries(_ package: String, _ pinned: String, _ available: String) throws -> String {
    let root = try freshRoot("\(package)-root")
    // [T-aojit-auto-compatible] ONE call. The repository only offers a
    // same-series build, so the script installs it without a second
    // confirmation. This used to return exit 26 and leave the install to a
    // separate approved pass; the user asked for that to go away.
    let (code, output) = try run(root: root, state: "normal", spec: "\(package)=\(pinned)")
    let db = try String(contentsOf: root.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
    check("\(package) \(pinned) auto-installs same-series \(available) in one pass",
          code == 0
            && output.contains("AOJIT-COMPATIBLE \(package)=\(available)")
            && !output.contains("AOJIT-FALLBACK-USED")
            && output.contains("AOJIT-INSTALLED \(package)=\(available)")
            && db.contains("P:\(package)\nV:\(available)"))
    return output
}

print("▶️ Exact and compatible package scenarios")
_ = try autoInstallSameSeries("python3", "3.12.15-r0", "3.12.16-r0")
_ = try autoInstallSameSeries("nodejs", "22.23.2-r0", "22.23.5-r0")
_ = try autoInstallSameSeries("openssh-client-default", "9.9_p2-r0", "9.9_p2-r1")
_ = try autoInstallSameSeries("openssh-client-common", "9.9_p2-r0", "9.9_p2-r1")
for package in ["openssh-client-default", "openssh-client-common"] {
    let crossSeriesRoot = try freshRoot("\(package)-cross-series-root")
    let (crossCode, crossOutput) = try run(root: crossSeriesRoot, state: "normal",
                                           spec: "\(package)=9.9_p2-r0", versionOverride: "9.10.0-r0")
    let crossDB = try String(contentsOf: crossSeriesRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
    // The fake `apk update` appends a blank line to emulate the real update
    // touching apk state; the script correctly re-baselines after it. Compare
    // normalized contents so this refusal test still proves no package landed.
    let crossDBNormalized = crossDB.trimmingCharacters(in: .whitespacesAndNewlines)
    check("\(package) rejects 9.10.0-r0 as outside 9.9 series without changing installed DB",
          crossCode == 25 && crossOutput.contains("\(package)=9.10.0-r0")
            && crossDBNormalized == "P:apk-tools\nV:2.14.4-r0"
            && !crossDB.contains("P:\(package)"))
}
let missingRoot = try freshRoot("missing-exact-root")
// [T-aojit-auto-compatible] The exact pin is absent from the index; the
// repository's only version is in the same major.minor series, so this is also
// a single pass with no approval step.
let (missingCode, missingOutput) = try run(root: missingRoot, state: "unpinned", spec: "python3=3.12.15-r0")
let missingDB = try String(contentsOf: missingRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("missing exact repo version installs the same-series build directly",
       missingCode == 0
         && missingOutput.contains("AOJIT-COMPATIBLE python3=3.12.16-r0")
         // The pure-name fetch brings the same-series build, so the strict
         // offline plan matches and the safe path succeeds without fallback.
         && !missingOutput.contains("AOJIT-FALLBACK-USED")
         && missingOutput.contains("AOJIT-INSTALLED python3=3.12.16-r0")
         && missingDB.contains("P:python3\nV:3.12.16-r0"))

let exactRoot = try freshRoot("exact-root")
let (exactCode, exactOutput) = try run(root: exactRoot, state: "normal", spec: "python3=3.12.16-r0")
let exactCalls = try String(contentsOf: callLog, encoding: .utf8)
let exactFetchCalls = exactCalls.split(separator: "\n").map(String.init).filter { $0.hasPrefix("fetch --recursive") }
// The call log is shared by every scenario and only appended to. Earlier
// same-series scenarios legitimately fetched python3 by name, so select the
// python fetch lines rather than assuming this scenario owns the whole log.
let exactPythonFetches = exactFetchCalls.filter { $0.hasSuffix("--no-progress python3") }
let exactPinnedFetches = exactFetchCalls.filter { $0.contains("--no-progress python3=") }
// The call log also contains planning/offline simulate calls that legitimately
// pin name=version. Only the FETCH call must use the plain package name.
check("exact available version uses safe offline path with pure-name fetch and no fallback",
      exactCode == 0 && !exactOutput.contains("AOJIT-FALLBACK-USED")
        && exactOutput.contains("AOJIT-INSTALLED python3=3.12.16-r0")
        && !exactPythonFetches.isEmpty
        && exactPythonFetches.allSatisfy { $0.contains("fetch --recursive --cache-dir") && $0.contains("--output ") }
        && exactPinnedFetches.isEmpty)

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
// [T-aojit-auto-compatible] A plan that pulls in dependencies is still
// additions-only, so it installs in the same pass; the dependency must land too
// and the final package map is still verified by the script.
let (dependencyCode, dependencyOutput) = try run(root: dependentRoot, state: "dependency", spec: "python3=3.12.15-r0")
let dependencyDB = try String(contentsOf: dependentRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("dependency plan installs the same-series package and its new dependency in one pass",
      dependencyCode == 0
        && dependencyOutput.contains("AOJIT-COMPATIBLE python3=3.12.16-r0")
        && dependencyOutput.contains("AOJIT-INSTALLED python3=3.12.16-r0")
        && dependencyDB.contains("P:ca-certificates")
        && dependencyDB.contains("P:python3"))
// A broken/incomplete private cache safely falls back to official online add.
let nodepsRoot = try freshRoot("nodeps-root")
let (nodepsCode, nodepsOutput) = try run(root: nodepsRoot, state: "nodeps", spec: "python3=3.12.15-r0")
let nodepsDB = try String(contentsOf: nodepsRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("offline missing dependency triggers online fallback and succeeds",
      nodepsCode == 0 && nodepsOutput.contains("masked in: --no-network")
        && nodepsOutput.contains("AOJIT-FALLBACK online add python3")
        && nodepsOutput.contains("AOJIT-FALLBACK-USED")
        && nodepsDB.contains("P:python3\nV:3.12.16-r0"))
let fetchFailRoot = try freshRoot("fetch-fail-root")
let (fetchFailCode, fetchFailOutput) = try run(root: fetchFailRoot, state: "fetch-fail", spec: "python3=3.12.15-r0")
check("fetch failure falls back online when world/db remain untouched",
      fetchFailCode == 0 && fetchFailOutput.contains("AOJIT-FALLBACK-USED"))
let fallbackFailRoot = try freshRoot("fallback-fail-root")
let (fallbackFailCode, fallbackFailOutput) = try run(root: fallbackFailRoot, state: "online-fail", spec: "python3=3.12.15-r0")
check("online fallback failure remains a final error without claiming fallback success",
      fallbackFailCode == 28 && fallbackFailOutput.contains("AOJIT-FALLBACK online add python3")
        && !fallbackFailOutput.contains("AOJIT-FALLBACK-USED"))
// 索引字节重写不改变计划时应成功；计划或 world/db 漂移必须先于安装被拒绝。
let indexChangeRoot = try freshRoot("index-change-root")
let (indexChangeCode, indexChangeOutput) = try run(root: indexChangeRoot, state: "index-change", spec: "python3=3.12.15-r0")
let indexChangeDB = try String(contentsOf: indexChangeRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("index byte rewrite with same plan is allowed",
      indexChangeCode == 0 && indexChangeOutput.contains("AOJIT-INSTALLED python3=3.12.16-r0")
        && indexChangeDB.contains("P:python3\nV:3.12.16-r0"))

let planDriftRoot = try freshRoot("plan-drift-root")
let (planDriftCode, planDriftOutput) = try run(root: planDriftRoot, state: "plan-drift", spec: "python3=3.12.15-r0")
let planDriftDB = try String(contentsOf: planDriftRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("offline plan drift falls back online when package state remains unchanged",
      planDriftCode == 0 && planDriftOutput.contains("AOJIT-FALLBACK-USED")
        && planDriftDB.contains("P:python3\nV:3.12.16-r0"))
let updateBaselineRoot = try freshRoot("update-baseline-root")
let (updateBaselineCode, _) = try run(root: updateBaselineRoot, state: "normal", spec: "python3=3.12.15-r0")
let updateBaselineDB = try String(contentsOf: updateBaselineRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
check("apk update database touch is included in the refreshed baseline",
      updateBaselineCode == 0 && updateBaselineDB.contains("P:python3\nV:3.12.16-r0"))

for drift in ["world-drift", "db-drift"] {
    let concurrentRoot = try freshRoot("\(drift)-root")
    let (concurrentCode, concurrentOutput) = try run(root: concurrentRoot, state: drift, spec: "python3=3.12.15-r0")
    let concurrentDB = try String(contentsOf: concurrentRoot.appendingPathComponent("lib/apk/db/installed"), encoding: .utf8)
    check("\(drift) after download refuses before installing requested package",
          concurrentCode == 27 && !concurrentDB.contains("P:python3")
            && !concurrentOutput.contains("AOJIT-FALLBACK-USED"))
}

print("▶️ Wiring and guarantee boundaries")
check("production source parses apk installed-database package/version records",
      source.contains("enum AOJITPackageProbe")
      && source.contains("static func packageName(from spec: String) -> String")
      && source.contains("static func installedVersions(in text: String) -> [String: String]")
      && source.contains("if let package, let version { result[package] = version }")
      && source.contains("if line.hasPrefix(\"P:\")")
      && source.contains("} else if line.hasPrefix(\"V:\")"))
let modelStart = source.range(of: "final class AOJITSettingsModel:")!.lowerBound
let viewStart = source.range(of: "struct AOJITSettingsSection: View {")!.lowerBound
let view = String(source[viewStart...])
check("one shared operation gate spans RootFS page instances", source[modelStart...viewStart].contains("static let shared = AOJITSettingsModel()") && view.contains("@StateObject private var model = AOJITSettingsModel.shared"))
// [T-aojit-auto-compatible] The same-series build installs in the first pass;
// the single confirmation still describes additions-only install behavior.
check("cross-series still refuses and same-series needs no second confirmation",
      !script.contains("exit 26")
        && script.contains("exit 25")
        && script.contains("AOJIT-COMPATIBLE ")
        && !view.contains("Review compatible version")
        && source.contains("model.fix(image)"))
let eligibilityStart = view.range(of: "private func needsFix(_ image: AOJITImage) -> Bool {")!.lowerBound
let eligibilityEnd = view.range(of: "    @ViewBuilder", range: eligibilityStart..<view.endIndex)!.lowerBound
let eligibility = String(view[eligibilityStart..<eligibilityEnd])
check("installed family/mismatch states do not offer invalid package installs",
      view.contains("if image.apkSpec != nil, needsFix(image)")
       && eligibility.contains("case .notInstalled: return true")
       && eligibility.contains("default: return false")
       && eligibility.contains("installedPackageVersions[AOJITPackageProbe.packageName(from: spec)] == nil")
       && !view.contains("Install \\(image.build.package) for full speed"))
check("bundled restore is gated on the .apk files having shipped",
      view.contains("AOJITPackageRepair.bundledAPKsAvailable(for: image)")
       && source.contains("static func bundledAPKsAvailable(for image: AOJITImage) -> Bool")
       && source.contains(".gitignore")
       && source.contains("allSatisfy")
       // The button still EXISTS — it is wrapped by the availability check, so
       // it is simply unreachable when the packages are missing. Assert the
       // gate, not the absence of the control.
       && view.contains("Restore bundled \\(image.build.package)"))
check("family state retains partial AOJIT semantics",
      view.contains("case .family: badge(\"Partial\", color: .blue)")
      && view.contains("code unchanged since \\(image.build.package) runs from the image, the rest is emulated."))
check("scripts never blindly remove packages or claim full rollback", !script.contains("apk del") && script.contains("Keep the real guest world and installed database in the solver"))
check("Swift script source contains no legacy bogus escaped assertions", !source.contains("shellSection"))
check("same numeric major/minor accepts underscore patch-series updates and rejects cross-series",
       source.contains("match($0, /^[0-9]+\\.[0-9]+/)")
         && source.contains("case \"$version\" in \"$minor\".*|\"$minor\"_*|\"$minor\"-*)"))
check("index byte equality is removed while final offline plan and world/database checks stay required",
       script.contains("live_plan=$(apk add --simulate --cache-dir \"$cache\" --no-network --no-progress \"$requested\"")
         && script.contains("apk add --cache-dir \"$cache\" --no-network --no-progress \"$requested\"")
         && script.contains("live_parsed") && script.contains("unchanged || exit 27")
         && !script.contains("indexes=") && !script.contains("index_fingerprint"))
// [T-r11-aojit-plan-online] apk-tools 2.14 `--no-network` masks every package
// that is not in the cache yet (commit.c), and the private cache is empty
// until fetch. Planning after `apk update` must therefore be online; only the
// post-fetch live plan and the final install stay offline.
check("plan discovery after apk update is online (no --no-network in simulate())",
       script.contains("simulate() { apk add --simulate --cache-dir \"$cache\" --no-progress \"$1\" 2>&1; }")
         && !script.contains("simulate() { apk add --simulate --cache-dir \"$cache\" --no-network"))
// [T-r11-aojit-fetch-out] `apk fetch` writes to the CWD unless --output/-o is
// given; --cache-dir is not an output directory (app_fetch.c). Stage the whole
// dependency graph into the same private cache the offline steps read.
check("offline install fetches by pure name and fallback verifies the installed version",
       script.contains("apk fetch --recursive --cache-dir \"$cache\" --output \"$cache\" --no-progress \"$pkg\"")
         && !script.contains("apk fetch --recursive --cache-dir \"$cache\" --output \"$cache\" --no-progress \"$requested\"")
         && script.contains("AOJIT-FALLBACK-USED")
         && script.contains("apk add --no-progress \"$pkg\"")
         && !script.contains("apk cache --cache-dir")
         && !script.contains("--add-dependencies"))
check("runtime report parses image count and tracks a missing report",
       source.contains("var imageCount: Int?") && source.contains("var hasReport = false")
         && source.contains("parts.first == \"images:\"") && source.contains("imageCount = count")
         && source.contains("var didRefresh = false"))
// [T-r11-aojit-list] The R10 no-image card + plain tools checklist hid the
// module list until the kernel was started. R11 always shows the module list.
check("the R10 no-image card and tools checklist are removed from the section",
       !view.contains("hasNoBuiltInImages") && !view.contains("toolsChecklist")
         && !view.contains("noImagesCard") && !view.contains("installTool(")
         && view.contains("ForEach(builtInImages) { image in")
         && view.contains("notBuiltInFooter") && view.contains("model.fix(image)"))
let builtInSetSource = between(source,
                               "static let builtInImageFiles: Set<String> = [",
                               "]")
let builtInFiles = builtInSetSource.components(separatedBy: "\"").filter { $0.hasPrefix("aot_") }
let catalogStart = source.range(of: "static let catalog: [AOJITImage] = [")!.upperBound
let catalogEnd = source.range(of: "\n    ]\n", range: catalogStart..<source.endIndex)!.lowerBound
let catalogSource = String(source[catalogStart..<catalogEnd])
let catalogImageFiles = Set(
    catalogSource.components(separatedBy: "build: AOJITBuild(file: \"")
        .dropFirst()
        .compactMap { $0.components(separatedBy: "\"").first }
        .filter { $0.hasPrefix("aot_") && $0.hasSuffix(".S") })
// R12 records the full official 1.17 set (25 images). The built-in set must
// equal the catalog exactly: no linked image hidden, no unlinked image claimed.
check("built-in set matches every catalog image and includes the full R12 set",
       catalogImageFiles.count == 25
         && Set(builtInFiles) == catalogImageFiles
         && builtInFiles.contains { $0.hasPrefix("aot_libcrypto_") }
         && builtInFiles.contains { $0.hasPrefix("aot_py_json_") }
         && builtInFiles.contains { $0.hasPrefix("aot_pcre2_") }
         && builtInFiles.contains { $0.hasPrefix("aot_ssh_") }
         && builtInFiles.contains { $0.hasPrefix("aot_scp_") })
check("built-in flags drive the list and the not-built-in secondary section",
       source.contains("var isBuiltIn: Bool { AOJITImage.builtInImageFiles.contains(build.file) }")
         && view.contains("AOJITImage.catalog.filter(\\.isBuiltIn)")
         && view.contains("AOJITImage.catalog.filter { !$0.isBuiltIn }"))
check("installed package version reports additions-only replacement refusal",
      source.contains("case 21: self.fixError = AppLocalized(\"Already installed: \\(detail). No package was replaced or downgraded."))
if failures > 0 { exit(1) }
print("AOJITRepairTests passed")
