# -*- coding: utf-8 -*-
"""R8 integration checks that do not need a Swift compiler.

These are structural checks only. They catch the exact regressions found in
the 2026-12-20 device report; they do not replace the Swift CI run or a device.
"""
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IOS = os.path.join(ROOT, "src", "ios")
failures = 0


def check(label, ok):
    global failures
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures += 1


def read(rel):
    return open(os.path.join(IOS, rel.replace("/", os.sep)), encoding="utf-8").read()


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return "\n".join(re.sub(r"//.*$", "", line) for line in text.split("\n"))


def between(text, start, end):
    a = text.find(start)
    b = text.find(end, a + len(start)) if a >= 0 else -1
    return text[a:b] if a >= 0 and b >= 0 else ""


print("== navigation: R9 independent sheets, no hidden programmatic push ==")
offload = strip_comments(read("Views/Settings/OffloadPermissionSettingsView.swift"))
backup = strip_comments(read("Views/Settings/BackupSettingsView.swift"))
market = strip_comments(read("Views/ContentView/Sheets/MarketplaceView.swift"))
check("Permissions opens EnhancedBackgroundSettingsView in a lazy sheet",
      "Button {" in offload and "isBackgroundSheetPresented = true" in offload
      and ".sheet(isPresented: $isBackgroundSheetPresented)" in offload
      and "CompatNavigationStack {" in offload
      and offload.count("EnhancedBackgroundSettingsView()") == 1
      and "NavigationLink {" not in offload and "NavigationLink(" not in offload)
check("Permissions has no hidden/empty/collapsing push plumbing",
      not any(x in offload for x in [
          "swipeEditDestination", "backgroundPage", "NavigationLink(isActive",
          "EmptyView()", ".hidden()", ".frame(width: 0, height: 0)"]))
check("Permissions Button draws exactly one manual chevron",
      offload.count("chevron.right") == 1)
backup_dest = between(backup, "private var destinationSection: some View {",
                      "private func destinationBinding(for folder:")
check("Backup destination row is a Button that captures the tapped value",
      "destinationDetail = .remote(r)" in backup_dest
      and "destinationDetail = .folder(folder)" in backup_dest
      and ".buttonStyle(.plain)" in backup_dest
      and "NavigationLink {" not in backup_dest and "NavigationLink(" not in backup_dest)
check("Backup detail views exist only inside the lazy sheet closure",
      ".sheet(item: $destinationDetail) { detail in" in backup
      and backup.count("BackupDestinationDetailView(target: .remote(r))") == 1
      and backup.count("BackupDestinationDetailView(target: .folder(folder))") == 1
      and "BackupDestinationDetailView" not in backup_dest)
check("Backup destination sheet has its own navigation stack and Done buttons",
      "CompatNavigationStack {" in backup
      and backup.count('Button(AppLocalized("Done")) { destinationDetail = nil }') == 2)
check("Backup no longer stores ids/re-reads a dynamic destination",
      not any(x in backup for x in [
          "swipeEditDestination", "openedRemote", "openedFolder", "openedRemoteName",
          "openedFolderId", "NavigationLink(isActive", "EmptyView()"]))
check("Backup Toggles stay siblings of the destination Buttons",
      backup.count(".frame(maxWidth: .infinity, alignment: .leading)") >= 2)
check("Marketplace has no eager NavigationLink(destination:)",
      "NavigationLink(destination:" not in market)
load_more = between(market, "private var loadMoreRow: some View", "private var skillsList")
check("Marketplace load-more row has no onAppear auto pagination",
      load_more and ".onAppear" not in load_more)
check("Marketplace keeps an explicit Load More button",
      'Button(AppLocalized("Load More"))' in load_more and "mcpModel.loadMore()" in load_more)
check("Marketplace loadMore still has the cursor + single-flight guard",
      "guard let cursor = nextCursor, !isLoading, !isLoadingMore else { return }" in market)
check("MCP and Skills rows use trailing-closure NavigationLinks",
      "MarketplaceMCPDetailView(server: server)" in market
      and "MarketplaceSkillDetailView(item: item)" in market
      and "NavigationLink(destination:" not in market)

print()
print("== AOJIT: index bytes are not the plan; snapshot is after update ==")
aojit = read("Views/Rootfs/AOJITSettingsView.swift")
m = re.search(r'#"""(.*?)"""#', aojit, re.S)
script = m.group(1) if m else ""
script_code = "\n".join(line for line in script.split("\n") if not line.strip().startswith("#"))
update_at = script_code.find("apk update --cache-dir")
snapshot_at = script_code.find('snapshot=$(sha256sum "$world" "$db")')
check("world/db snapshot is taken AFTER apk update (R6 regression guard)",
      0 <= update_at < snapshot_at)
check("no APKINDEX byte-hash equality gate remains",
      "indexes=$(sha256sum" not in script_code
      and 'sha256sum "$cache"/APKINDEX' not in script_code)
check("planning simulate is online after apk update (apk-tools masks uncached packages under --no-network)",
      'simulate() { apk add --simulate --cache-dir "$cache" --no-progress "$1" 2>&1; }' in script_code
      and 'simulate() { apk add --simulate --cache-dir "$cache" --no-network' not in script_code)
check("apk fetch stages the full graph by pure package name into private cache",
      'apk fetch --recursive --cache-dir "$cache" --output "$cache" --no-progress "$pkg"' in script_code
      and 'apk fetch --recursive --cache-dir "$cache" --output "$cache" --no-progress "$requested"' not in script_code)
check("safe offline failures fall back only after unchanged database checks",
      'echo "AOJIT-FALLBACK online add $pkg"' in script_code
      and 'cmp -s "$world" "$backup/world"' in script_code
      and 'cmp -s "$db" "$backup/installed"' in script_code
      and 'AOJIT-FALLBACK-USED' in script_code)
check("download is re-simulated offline and compared by version + package set",
      'live_plan=$(apk add --simulate --cache-dir "$cache" --no-network' in script_code
      and '[ "$(info_version "$live_parsed")" = "$(info_version "$parsed")" ]' in script_code
      and '[ "$(info_names "$live_parsed")" = "$names" ]' in script_code)
check("same-series one-pass install remains and no candidate/case26 dead path remains",
      "AOJIT-COMPATIBLE " in script_code and "exit 26" not in script_code
      and "AOJIT-CANDIDATE" not in script_code and "AOJITCandidate" not in aojit
      and "pendingCandidate" not in aojit and "case 26:" not in aojit)
check("runtime image count is parsed from /proc/ish/jit",
      "var imageCount: Int?" in aojit and 'parts.first == "images:"' in aojit
      and "imageCount = count" in aojit)
check("R11 always lists the built-in images and never presents unbuilt modules as available",
      "static let builtInImageFiles: Set<String> = [" in aojit
      and "var isBuiltIn: Bool { AOJITImage.builtInImageFiles.contains(build.file) }" in aojit
      and "ForEach(builtInImages) { image in" in aojit
      and "hasNoBuiltInImages" not in aojit and "toolsChecklist" not in aojit
      and "if model.didRefresh, model.runtime.imageCount == 0" not in aojit)
check("AOJIT install remains reachable when no images are linked",
      "model.fix(image)" in aojit)

print()
print("== Runtime JIT: configured size reaches libish and is reported ==")
jit = open(os.path.join(ROOT, "deps", "ish", "asbestos", "guest-arm64", "jit.c"), encoding="utf-8").read()
jit_h = open(os.path.join(ROOT, "deps", "ish", "asbestos", "guest-arm64", "jit.h"), encoding="utf-8").read()
kernel = read("iSH/ISHKernel.m")
tools = read("Views/Settings/ToolsSettingsView.swift")
check("libish exposes ish_jit_set_region_size",
      "void ish_jit_set_region_size(size_t bytes)" in jit
      and "void ish_jit_set_region_size(size_t bytes);" in jit_h)
check("self-map mapping uses region_capacity, not fixed REGION_SIZE",
      "map_dual(region_capacity)" in jit and "map_jit(region_capacity)" in jit
      and "mmap(NULL, bytes," in jit)
check("/proc/ish/jit reports real region_capacity",
      "(unsigned) (region_capacity >> 20)" in jit
      and "region_full ? region_capacity : (size_t) region_used" in jit)
check("self-map route passes agent.jit.regionMB to libish before first translation",
      'integerForKey:@"agent.jit.regionMB"' in kernel
      and "ish_jit_set_region_size((size_t) mb << 20)" in kernel)
check("UI exposes 16...256, defaults to 192 and says the size applies at next launch",
      'private var jitRegionMB: Int = 192' in tools
      and "Stepper(value: $jitRegionMB, in: 16...256, step: 16)" in tools
      and "Applied when Minis next launches: the region is allocated once and does not grow." in tools)

print()
print("== first-token telemetry ==")
telemetry = read("Views/Chat/AIChatView/Support/SessionTelemetry.swift")
bar = read("Views/Chat/AIChatView/Composer/SessionTelemetryBar.swift")
input_bar = read("Views/Chat/AIChatView/AIChatView+InputBar.swift")
sse = read("Agent/Chat/AIChatViewModel+SSEStream.swift")
loop = read("Agent/Chat/AIChatViewModel+AgentLoop.swift")
check("SessionTelemetry carries optional firstTokenLatency",
      "let firstTokenLatency: TimeInterval?" in telemetry
      and "firstTokenLatency: vm.sessionFirstTokenLatency" in input_bar)
check("telemetry bar renders First Token only from a measured value",
      "telemetry.firstTokenLatency" in bar
      and "First token %@" in bar)
check("first-token clock marks only real output events",
      "final class FirstTokenClock" in sse and "func isFirstTokenEvent" in sse
      and "Self.isFirstTokenEvent(event)" in sse
      and "case .contentBlockStart, .toolCallComplete, .streamTrace, .usage," in sse)
check("agent loop creates one clock per user turn, reuses it for retries/fallbacks, records once",
      "var firstTokenClock: FirstTokenClock?" in loop and "awaitingTurnFirstToken" in loop
      and "recordFirstTokenLatency(firstTokenLatency)" in loop)
check("first-token value is reset for a new turn / session reload",
      "resetFirstTokenLatency()" in loop
      and "resetFirstTokenLatency()" in read("Agent/Chat/AIChatViewModel+Persistence.swift"))

print()
print("== RootFS first entry + MinisDev layout ==")
rootfs = strip_comments(read("Views/Rootfs/RootfsManagementView.swift"))
on_appear = between(rootfs, ".onAppear {", ".onReceive(NotificationCenter.default.publisher")
check("Rootfs onAppear refreshes then attempts automatic first install",
      on_appear.find("viewModel.refresh()") >= 0
      and on_appear.find("viewModel.automaticallyInstallRootfsOnFirstAppearance()") > on_appear.find("viewModel.refresh()"))
auto = between(rootfs, "func automaticallyInstallRootfsOnFirstAppearance()", "func refresh(force:")
check("auto-install is one-shot and respects maintenance/session/backup gates",
      "didAttemptAutomaticRootfsInstallation" in auto
      and "pendingMaintenanceOperation == nil" in auto
      and "RootfsMaintenanceState.shared.pendingOperation() == nil" in auto
      and "SessionActivityTracker.shared.busySessions.isEmpty" in auto
      and "!BackupRunController.shared.isRunning" in auto
      and "beginRootfsAction(.install)" in auto)
check("MinisDev Advanced disclosure is removed and actions are visible",
      "showMinisDevDetails" not in rootfs
      and "DisclosureGroup" not in between(rootfs, "private var minisDevSection", "private var minisDevStatusRow")
      and "minisDevURLField" in between(rootfs, "private var minisDevSection", "private var minisDevStatusRow"))
url_field = between(rootfs, "private var minisDevURLField: some View", "private var minisDevProgressRow")
check("URL field uses a light dynamic system background, not tertiarySystemFill",
      "UIColor.secondarySystemBackground" in url_field and "tertiarySystemFill" not in url_field)

print()
print("== localization catalog ==")
catalog = json.load(open(os.path.join(IOS, "Localizable.xcstrings"), encoding="utf-8"))["strings"]
new_keys = [
    "First Token",
    "First token %@",
    "Applied when Minis next launches: the region is allocated once and does not grow.",
    "Runs the ARM64 translator instead of the gadget dispatcher. The code region uses the size set above and is fixed when Minis launches, so restart after changing it. Below iOS 26 a TrollStore or jailbroken device takes the self-mapped route; on iOS 26/27 only an attached debugger (StikDebug) or a platform binary can grant executable memory.",
    "This build has no AOJIT images; installing packages will not enable AOJIT acceleration.",
    "No AOJIT images in this build",
    "Checking AOJIT image availability…",
    "AOJIT image availability could not be read.",
    # R11: built-in vs not-built-in AOJIT rows and the telemetry compaction count.
    "Not built into this build",
    "These modules have no image in this build. They keep using runtime JIT; installing them does not enable AOJIT for them.",
    "compacted %d times",
]
for key in new_keys:
    entry = catalog.get(key, {})
    locs = entry.get("localizations", {})
    ok = all(locs.get(lang, {}).get("stringUnit", {}).get("state") == "translated"
             for lang in ("en", "zh-Hans", "zh-Hant"))
    ok = ok and locs.get("en", {}).get("stringUnit", {}).get("value") == key
    check("three-locale catalog entry: " + key[:65], ok)

print()
if failures:
    print(f"{failures} FAILURE(S)")
    sys.exit(1)
print("ALL R8 STATIC CHECKS PASSED")
