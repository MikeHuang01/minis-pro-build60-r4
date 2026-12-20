#!/usr/bin/env python3
"""[T-r10-aojit-catalog] Keep AOJITImage.catalog honest after recording.

The catalog in src/ios/Views/Rootfs/AOJITSettingsView.swift pins a recorded
file name, build-id, package and apkSpec per module. Those go stale the moment
the Alpine repo moves (R10: python3 3.12.15 -> 3.12.16, nodejs 22.23.2 -> …):
the screen would then claim a "recorded build" the app does not actually carry,
and "Fix" would pin a version that no longer exists.

The recorder writes `deps/aot/catalog_fragment.json`, one entry per image it
actually produced:

    [{"file": "aot_python3_3.12.16-r0.S", "module": "...", "family": "...",
      "build_id": "<40 hex>", "package": "python3-3.12.16-r0"}, …]

This script rewrites, IN PLACE, the catalog entry whose current file name
shares the same `aot_<short>_` prefix: its `file`, `buildId`, `package` and
`apkSpec`, and it rewrites the `AOJITImage.builtInImageFiles` set so the UI
only lists the images actually linked into this build. Rows NOT in the
fragment stay in the catalog as "not built in" reference data; the UI never
offers Fix/Restore or claims Ready/Partial for a module with no built-in image.

Usage:
    python3 scripts/r10_sync_aojit_catalog.py deps/aot/catalog_fragment.json [--dry-run]

Exit 0 when every fragment entry updated a catalog row; 1 otherwise. Prints
what changed so the main agent can review before committing.
"""
import argparse
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
VIEW = os.path.join(ROOT, "src", "ios", "Views", "Rootfs", "AOJITSettingsView.swift")

FILE_RE = re.compile(r"^aot_(.+?)_([0-9].*)\.S$")


def split_file(name):
    m = FILE_RE.match(name)
    return (m.group(1), m.group(2)) if m else (None, None)


def package_name(pkgver):
    """'python3-3.12.16-r0' -> ('python3', '3.12.16-r0')."""
    m = re.match(r"^(.*?)-([0-9][^-]*(?:-r\d+)?)$", pkgver)
    return (m.group(1), m.group(2)) if m else (pkgver, "")


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("fragment")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    frag = json.load(open(args.fragment, encoding="utf-8"))
    src = open(VIEW, encoding="utf-8").read()
    changed, unmatched = 0, []
    fragment_files = sorted({os.path.basename(e["file"]) for e in frag})

    for e in frag:
        short, _ver = split_file(os.path.basename(e["file"]))
        if not short:
            unmatched.append(e["file"])
            continue
        pkg, ver = package_name(e["package"])
        # Find the catalog block whose `file:` starts with aot_<short>_; it is
        # the single `AOJITImage(` ... `)` entry that owns that file name.
        m = re.search(r'file:\s*"(aot_%s_[^"]+)"' % re.escape(short), src)
        if not m:
            unmatched.append(f"{e['file']} (no catalog entry for aot_{short}_*)")
            continue
        # Bounds of this entry: from the enclosing `AOJITImage(` to the next one.
        blk_start = src.rfind("AOJITImage(", 0, m.start())
        nxt = src.find("AOJITImage(", m.end())
        blk_end = nxt if nxt != -1 else src.find("\n    ]\n", m.end())
        blk_end = blk_end if blk_end != -1 else len(src)
        block = src[blk_start:blk_end]
        new = block
        new = re.sub(r'file:\s*"aot_[^"]+"', 'file: "%s"' % os.path.basename(e["file"]), new, count=1)
        new = re.sub(r'buildId:\s*"[0-9a-f]*"', 'buildId: "%s"' % e["build_id"], new, count=1)
        new = re.sub(r'package:\s*"[^"]*"', 'package: "%s %s"' % (pkg, ver), new, count=1)
        # apkSpec only exists on non-core rows; rewrite a literal `pkg=ver`.
        new = re.sub(r'apkSpec:\s*"[^"=]*=?[^"]*"', 'apkSpec: "%s=%s"' % (pkg, ver), new, count=1)
        if new != block:
            src = src[:blk_start] + new + src[blk_end:]
            changed += 1
            print(f"UPDATE aot_{short}: {os.path.basename(e['file'])} "
                  f"({e['build_id'][:8]}…) pkg {pkg} {ver}")

    # [T-r11-aojit-bundled] The UI's built-in set must be exactly the recorded
    # fragment. R10 left the catalog with 30+ historical rows and the screen
    # treated an installed build-id match as "Ready" even when no image was
    # linked; the user saw modules that are not in this build as available.
    # Rewrite the whole set so a future recording also drops stale entries.
    literal = ", ".join('"%s"' % f for f in fragment_files)
    replacement = 'static let builtInImageFiles: Set<String> = [%s]' % literal
    pattern = r'static let builtInImageFiles: Set<String> = \[[^\n]*\]'
    if not re.search(pattern, src):
        print("ERROR builtInImageFiles declaration not found in AOJITSettingsView.swift")
        return 1
    new_src = re.sub(pattern, lambda _m: replacement, src, count=1)
    if new_src != src:
        src = new_src
        changed += 1
        print("UPDATE builtInImageFiles: %d image(s) — %s"
              % (len(fragment_files), ", ".join(fragment_files)))

    for u in unmatched:
        print(f"WARN unmatched: {u}")
    if args.dry_run:
        print(f"(dry run) {changed} catalog row(s) would change")
        return 0
    if changed:
        # Keep LF on Windows too: text-mode default would turn the whole
        # Swift file into CRLF and bury the real diff in line-ending noise.
        open(VIEW, "w", encoding="utf-8", newline="\n").write(src)
        print(f"wrote {changed} updated catalog row(s) to {VIEW}")
    else:
        print("catalog already up to date")
    return 0 if not unmatched else 1


if __name__ == "__main__":
    sys.exit(main())
