# -*- coding: utf-8 -*-
"""Register R12's new Swift sources in the app target (idempotent).

The Minis project uses explicit PBXFileReference / PBXBuildFile entries. New
files from R12 live under src/ios and are attached to the root Minis group by
their path relative to src/ios, then added to the app target's Sources phase.
Run from the repository root.
"""
import hashlib
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IOS = os.path.join(ROOT, "src", "ios")
PBX = os.path.join(IOS, "Minis.xcodeproj", "project.pbxproj")
APP_GROUP = "E51000031"
CANDIDATE_DIRS = [
    os.path.join(IOS, "Agent", "Network"),
    os.path.join(IOS, "Agent", "WebSearch"),
    os.path.join(IOS, "Shared", "Platform"),
    os.path.join(IOS, "Views", "Settings"),
    os.path.join(IOS, "Views", "Rootfs"),
]
# Extra individual new files (not in a new directory above).
EXPLICIT = [
    os.path.join(IOS, "NativeOffloads", "PeerBridge.swift"),
    os.path.join(IOS, "NativeOffloads", "MinisDiagShim.h"),
    os.path.join(IOS, "NativeOffloads", "MinisDiagShim.m"),
    os.path.join(IOS, "NativeOffloads", "ISHKernel+TransparentNetShim.h"),
    os.path.join(IOS, "NativeOffloads", "ISHKernel+TransparentNetShim.m"),
    os.path.join(IOS, "NativeOffloads", "BonjourOffload.h"),
    os.path.join(IOS, "NativeOffloads", "BonjourOffload.m"),
]

# Only R12 files are auto-added; do not touch any pre-existing unregistered file.
def candidates():
    out = []
    for d in CANDIDATE_DIRS:
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            if f.endswith(".swift"):
                p = os.path.join(d, f)
                rel = os.path.relpath(p, IOS).replace("\\", "/")
                if rel.startswith(("Agent/Network/", "Agent/WebSearch/", "Shared/Platform/")) \
                        or f in ("ContainerDnsSettingsView.swift",):
                    out.append(p)
    out.extend(EXPLICIT)
    return out


def main():
    raw = open(PBX, encoding="utf-8").read()
    # Files already present as PBXFileReference (by path/name).
    existing = set(re.findall(r'path = "?([^";]+)"?;', raw))
    existing_names = set(re.findall(r'/\* ([^*]+\.swift) \*/ = \{isa = PBXFileReference', raw))
    added = []
    new_entries_build = []
    new_entries_ref = []
    new_children = []
    new_sources = []
    for p in candidates():
        rel = os.path.relpath(p, IOS).replace("\\", "/")
        name = os.path.basename(p)
        if rel in existing or name in existing_names or ("/" + rel) in raw or ('"' + rel + '"') in raw:
            continue
        h = hashlib.sha1(rel.encode("utf-8")).hexdigest()
        fid = "E12F" + h[:20].upper()
        bid = "E12B" + h[:20].upper()
        while fid in raw or bid in raw:
            h = hashlib.sha1((rel + "salt").encode()).hexdigest()
            fid = "E12F" + h[:20].upper()
            bid = "E12B" + h[:20].upper()
        kind = ("sourcecode.c.objc" if name.endswith(".m")
                else "sourcecode.c.h" if name.endswith(".h") else "sourcecode.swift")
        compiled = name.endswith((".swift", ".m"))
        if compiled:
            new_entries_build.append(
                '\t\t%s /* %s in Sources */ = {isa = PBXBuildFile; fileRef = %s /* %s */; };\n'
                % (bid, name, fid, name))
        new_entries_ref.append(
            '\t\t%s /* %s */ = {isa = PBXFileReference; lastKnownFileType = %s; name = "%s"; path = "%s"; sourceTree = "<group>"; };\n'
            % (fid, name, kind, name, rel))
        new_children.append('\t\t\t\t%s /* %s */,\n' % (fid, name))
        if compiled:
            new_sources.append('\t\t\t\t%s /* %s in Sources */,\n' % (bid, name))
        added.append(rel)

    if not added:
        print("pbxproj already contains all R12 sources")
        return 0

    def insert_before(text, marker, block):
        i = text.find(marker)
        if i < 0:
            raise SystemExit("marker not found: " + marker)
        return text[:i] + block + text[i:]

    if new_entries_build:
        raw = insert_before(raw, "/* End PBXBuildFile section */", "".join(new_entries_build))
    raw = insert_before(raw, "/* End PBXFileReference section */", "".join(new_entries_ref))

    # Add to the root Minis app group (first PBXGroup E51000031).
    g = raw.find("\t\t%s /* Minis */ = {\n\t\t\tisa = PBXGroup;" % APP_GROUP)
    if g < 0:
        raise SystemExit("Minis app group not found")
    ch = raw.find("children = (\n", g)
    end = raw.find("\t\t\t);", ch)
    if ch < 0 or end < 0:
        raise SystemExit("Minis app group children not found")
    raw = raw[:end] + "".join(new_children) + raw[end:]

    # Add to the app target's Sources build phase (the one listing AOJITSettingsView.swift).
    m = None
    for mm in re.finditer(r'\t\t(\w+) /\* Sources \*/ = \{\n\t\t\tisa = PBXSourcesBuildPhase;.*?\n\t\t\};', raw, re.S):
        if "AOJITSettingsView.swift in Sources" in mm.group(0):
            m = mm
            break
    if not m:
        raise SystemExit("app Sources build phase not found")
    block = m.group(0)
    last_close = block.rindex("\t\t\t);")
    block2 = block[:last_close] + "".join(new_sources) + block[last_close:]
    raw = raw[:m.start()] + block2 + raw[m.end():]

    open(PBX, "w", encoding="utf-8", newline="\n").write(raw)
    print("added %d source(s) to app target:" % len(added))
    for x in added:
        print("  +", x)
    return 0


if __name__ == "__main__":
    sys.exit(main())
