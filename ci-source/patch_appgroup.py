#!/usr/bin/env python3
"""Make the app survive a sideload signature without App Groups.

`containerURL(forSecurityApplicationGroupIdentifier:)` returns nil when the
entitlement is absent or not provisioned (AltStore/SideStore with a free
account, or a re-signed IPA that lost `com.apple.security.application-groups`).
Call sites used to force-unwrap it, which is a Swift trap at launch:

  AIChatViewModel.minisAppGroupRoot   (AIChatViewModel+RequestBudget.swift)
  AIChatViewModel.minisConfigRoot     (AIChatViewModel+RequestBudget.swift)
  MinisApp.migrateSharedDirToAppGroup (MinisApp.swift)

The first two are on the launch path (SoulStore.refreshCache -> ...), so the
app died before the first frame. Fall back to the app's own Application Support
directory: FileProvider visibility is lost, everything else works.

This is DEFENSIVE HARDENING, not a required build step. feature.patch may
already carry the fix — in 1.6.0 build 5 it does (`SharedContainerStore
.containerURLOrFallback` plus a `guard let` in migrateSharedDirToAppGroup),
because that is what the real launch crash (SIGTRAP, MinisApp.swift:1181:106)
needed. So the script is idempotent and NEVER fails the pipeline: an
unrecognised shape means "already applied / not needed", not "build broken".

Matching is done on CODE lines only, so a comment that quotes the old
force-unwrap (as the crash-fix comment does) is never mistaken for the real
thing, and never gets rewritten.
"""
import pathlib
import sys

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "app")
patched = []


def find_code(text, needle):
    """Index of `needle` on a non-comment line, else -1."""
    start = 0
    while True:
        idx = text.find(needle, start)
        if idx == -1:
            return -1
        line_start = text.rfind("\n", 0, idx) + 1
        line_end = text.find("\n", line_start)
        line = text[line_start:] if line_end == -1 else text[line_start:line_end]
        if not line.lstrip().startswith("//"):
            return idx
        start = idx + 1


def rewrite(path, old, new, done_markers, label):
    """Replace `old` with `new` in code. Idempotent, never fatal."""
    if not path.exists():
        print(f"{label}: {path} missing — app-group fallback already applied / not needed")
        return
    try:
        s = path.read_text()
    except OSError as exc:
        print(f"{label}: cannot read {path} ({exc}) — skipping")
        return

    # Replace every code occurrence (minisAppGroupRoot + minisConfigRoot share
    # one shape). `new` never contains `old`, so this always terminates.
    hits = 0
    while True:
        idx = find_code(s, old)
        if idx < 0:
            break
        s = s[:idx] + new + s[idx + len(old):]
        hits += 1
        if hits > 8:  # belt and braces
            break
    if hits:
        path.write_text(s)
        patched.append(label)
        print(f"{label}: patched ({hits})")
        return

    for marker in done_markers:
        if find_code(s, marker) >= 0:
            print(f"{label}: app-group fallback already applied / not needed ({marker})")
            return
    print(f"{label}: target shape not found — app-group fallback already applied / not needed")


budget = root / "src/ios/Agent/Chat/AIChatViewModel+RequestBudget.swift"
rewrite(
    budget,
    old="""FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedContainerStore.appGroupID
        )!""",
    new="""(FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedContainerStore.appGroupID
        ) ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])""",
    done_markers=(
        "containerURLOrFallback",
        "?? FileManager.default.urls(for: .applicationSupportDirectory",
        "?? FileManager.default.urls(for: .documentDirectory",
    ),
    label="minisAppGroupRoot/minisConfigRoot",
)

apps = root / "src/ios/MinisApp.swift"
rewrite(
    apps,
    old='let container = fm.containerURL(forSecurityApplicationGroupIdentifier: "group.com.openminis.app")!',
    new='guard let container = fm.containerURL(forSecurityApplicationGroupIdentifier: "group.com.openminis.app") else { return }',
    done_markers=(
        "containerURLOrFallback",
        "containerURL(forSecurityApplicationGroupIdentifier: SharedContainerStore.appGroupID) else",
        "containerURL(forSecurityApplicationGroupIdentifier: \"group.com.openminis.app\") else {",
        "containerURL(forSecurityApplicationGroupIdentifier: \"group.com.openminis.app\") ?? ",
    ),
    label="migrateSharedDirToAppGroup",
)

# Non-fatal audit: keep remaining force-unwraps visible in the log so a future
# shape change is noticed, without ever failing the build.
for f in sorted(root.glob("src/ios/**/*.swift")):
    try:
        text = f.read_text()
    except OSError:
        continue
    hits = []
    for i, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        if "containerURL(forSecurityApplicationGroupIdentifier" in line and line.rstrip().endswith(")!"):
            hits.append(i)
    if hits:
        print(f"warning: {f.relative_to(root)}:{hits} still force-unwraps the App Group container")

print("patched app-group fallback in", root, "->", ", ".join(patched) if patched else "nothing to do")
sys.exit(0)
