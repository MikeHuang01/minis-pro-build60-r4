#!/usr/bin/env python3
"""[T-r10-aojit-images] Static check that deps/aot/*.S really fit THIS runtime.

An AOT image only loads into an ish whose ``abi`` (the value
``grep abi /proc/ish/jit`` prints, written into every image header by
``deps/ish/tools/jit_aot/gen.py``) equals the one that recorded it. An image
from another runtime is rejected at boot and shows as ``images: 0 in use`` —
exactly the R9 failure — so stale images must never reach a build. (R10 bumps
both REGION_SIZE to 256 MiB and JIT_CODE_VERSION, so the abi changes again;
do not hardcode any abi value here — it is read, never assumed.)

The authoritative "current" abi cannot be recomputed statically: ``jit_abi()``
hashes compiler-chosen struct offsets. So the recorder writes what it actually
saw into ``deps/aot/abi.txt`` and this script pins every image to it:

    abi=<hex, read from /proc/ish/jit of the recorder>
    jit_code_version=<N, parsed from jit.c at recording time>

Checks (each prints PASS/FAIL; any FAIL exits 1):

  1. runtime header: JIT_CODE_VERSION parsed from jit.c matches abi.txt's
     jit_code_version (a bump means the images are stale);
  2. every ``deps/aot/aot_*.S`` header: abi == abi.txt, a 40-hex build-id, a
     module path, a family pattern and a unique symbol;
  3. catalog consistency. R11 ships only the CORE images (default 6: musl,
     busybox, zlib, python, node, sqlite) while ``AOJITImage.catalog`` still
     lists the full set, so a catalog row WITHOUT a built-in image is normal
     ("not built into this build") and must NOT fail. The UI's
     ``AOJITImage.builtInImageFiles`` set (written by the sync script from the
     recorder fragment) must equal the linked image files exactly: a built-in
     image that is not marked would never be shown, and a marked image that is
     not linked would claim acceleration that does not exist. A catalog
     build-id that disagrees with a built-in image of the same name also fails.

Flags:
  --runtime-abi HEX    use HEX as the expected abi instead of abi.txt
  --aot-dir DIR        image directory (default: deps/aot)
  --require-images     an empty image set is a failure (release builds need
                       real images: R10 ships AOJIT, not a stub)
    --quiet-when-empty   with no images and no --require-images, stay silent
    --strict-catalog     a catalog build-id that disagrees with a built-in
                         image is a hard failure (default: warning). A fresh
                         recording of python3/nodejs legitimately differs until
                         scripts/r10_sync_aojit_catalog.py updates the catalog;
                         use --strict-catalog as the final release gate.

Run from the repository root: python3 scripts/r10_verify_aojit_images.py
"""
import argparse
import glob
import io
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
JIT_C = os.path.join(ROOT, "deps", "ish", "asbestos", "guest-arm64", "jit.c")
VIEW = os.path.join(ROOT, "src", "ios", "Views", "Rootfs", "AOJITSettingsView.swift")

failures = 0


def chk(label, ok):
    global failures
    print(("PASS " if ok else "FAIL ") + label)
    if not ok:
        failures += 1


def read(path):
    try:
        return io.open(path, encoding="utf-8").read()
    except OSError:
        return ""


def rel(path):
    """Path shown in messages; relpath can fail across Windows drives."""
    try:
        return os.path.relpath(path, ROOT)
    except ValueError:
        return path


def image_headers(path):
    """Mirror deps/aot/tools/image_info.py: abi / build-id / module / family /
    symbol live in the header at the end of every generated .S file."""
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        f.seek(max(0, size - 300000))
        t = f.read().decode("utf-8", "replace")
    # gen.py writes LF; normalise anyway so an image recorded on a CRLF host
    # still parses (image_info.py assumes LF, so this is a superset).
    t = t.replace("\r\n", "\n").replace("\r", "\n")
    info = {"file": os.path.basename(path), "size": size, "abi": None,
            "build_id": None, "module": None, "family": None, "symbol": None}
    sym = re.search(r"\.globl (_ish_aot_module_\w+)\n\1:\n(.*?)\n\s+\.p2align", t, re.S)
    fam = re.search(r"Lfamily:\n\s+\.asciz \"([^\"]*)\"", t)
    mod = re.search(r"Lpath:\n\s+\.asciz \"([^\"]*)\"", t)
    info["family"] = fam.group(1) if fam else None
    info["module"] = mod.group(1) if mod else None
    if sym:
        info["symbol"] = sym.group(1)
        body = sym.group(2)
        m = re.search(r"\.long 20, \d+, \d+, (\d+)", body)
        if m:
            info["abi"] = "%08x" % int(m.group(1))
        m = re.search(r"\.long 20\n\s+\.byte ([\d, ]+)", body)
        if m:
            info["build_id"] = "".join("%02x" % int(x) for x in m.group(1).split(","))
    return info


def jit_code_version():
    m = re.search(r"#define\s+JIT_CODE_VERSION\s+(\d+)", read(JIT_C))
    return int(m.group(1)) if m else None


def manifest(aot_dir):
    """(abi, jit_code_version) from abi.txt, or (None, None)."""
    text = read(os.path.join(aot_dir, "abi.txt"))
    abi = re.search(r"^\s*abi\s*=\s*([0-9a-fA-F]+)", text, re.M)
    ver = re.search(r"^\s*jit_code_version\s*=\s*(\d+)", text, re.M)
    return (abi.group(1).lower() if abi else None,
            int(ver.group(1)) if ver else None)


def catalog_files():
    """Image file names the app's AOJITImage.catalog lists."""
    return set(re.findall(r"build:\s*AOJITBuild\(file:\s*\"(aot_[^\"]+\.S)\"", read(VIEW)))


def catalog_built_in_files():
    """Image files the UI will actually list as built into this build."""
    text = read(VIEW)
    m = re.search(r"static let builtInImageFiles: Set<String> = \[(.*?)\]", text, re.S)
    return set(re.findall(r'"(aot_[^"]+\.S)"', m.group(1))) if m else set()


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runtime-abi")
    ap.add_argument("--aot-dir", default=os.path.join(ROOT, "deps", "aot"))
    ap.add_argument("--require-images", action="store_true")
    ap.add_argument("--quiet-when-empty", action="store_true")
    ap.add_argument("--strict-catalog", action="store_true")
    args = ap.parse_args()

    aot_dir = os.path.abspath(args.aot_dir)
    code_ver = jit_code_version()
    man_abi, man_ver = manifest(aot_dir)
    expected = (args.runtime_abi.lower() if args.runtime_abi else man_abi)
    files = sorted(glob.glob(os.path.join(aot_dir, "aot_*.S")))

    print(f"runtime header: JIT_CODE_VERSION {code_ver} "
          f"({rel(JIT_C)})")
    print(f"images: {len(files)} in {rel(aot_dir)}; "
          f"expected abi {expected or '(none)'}")

    # 1. jit.c vs the recorder's manifest.
    if man_ver is not None and code_ver is not None:
        chk(f"jit.c JIT_CODE_VERSION {code_ver} matches recorded {man_ver}",
            code_ver == man_ver)
    elif not files and not args.require_images:
        pass
    else:
        chk("recording manifest (deps/aot/abi.txt) present", man_ver is not None)

    if not files:
        if args.require_images:
            chk("release build carries at least one AOJIT image", False)
        elif not args.quiet_when_empty:
            print("WARN no aot_*.S in deps/aot (fine for a plain compile; "
                  "a release build must run the R10 recording first)")
        return 1 if failures else 0

    # 2. per-image header.
    if not expected:
        print("WARN no expected abi (no --runtime-abi and no deps/aot/abi.txt): "
              "image ABI cannot be proven against the runtime")
    symbols = []
    for path in files:
        h = image_headers(path)
        name = h["file"]
        chk(f"{name}: header parses (symbol, module, family, build-id)",
            bool(h["symbol"] and h["module"] and h["family"] and h["build_id"]))
        chk(f"{name}: abi {h['abi'] or '(missing)'} == runtime "
            f"{expected or '(unknown)'}",
            h["abi"] is not None and (expected is None or h["abi"] == expected))
        chk(f"{name}: build-id is 40 hex chars",
            bool(h["build_id"]) and re.fullmatch(r"[0-9a-f]{40}", h["build_id"] or "") is not None)
        if h["symbol"]:
            symbols.append(h["symbol"])
    chk("image symbols are unique across deps/aot",
        len(symbols) == len(set(symbols)))

    # 3. catalog consistency (one-directional: built-in => named).
    cat = catalog_files()
    present = {os.path.basename(p) for p in files}
    marked = catalog_built_in_files()
    unlisted = sorted(present - marked)
    falsely_marked = sorted(marked - present)
    not_built_in = sorted(cat - present)
    # A catalog row whose image is not built in is EXPECTED in R10 (core-only
    # recording). Say so, but do not fail: the UI shows those as "not built in".
    if not_built_in:
        print("INFO %d catalog row(s) have no built-in image (core-only build): %s"
              % (len(not_built_in), ", ".join(not_built_in[:6])
                 + (" …" if len(not_built_in) > 6 else "")))
    # A built-in image the catalog does not name is a real inconsistency: it
    # registers with the runtime but never appears on the AOJIT screen.
    chk("every linked .S is marked in AOJITImage.builtInImageFiles (unlisted: %s)"
        % (unlisted or "none"), not unlisted)
    chk("every marked built-in image is actually linked (stale marks: %s)"
        % (falsely_marked or "none"), not falsely_marked)

    # Catalog build-ids must agree with a built-in image of the same file name,
    # so the screen never claims a stale recorded build for a present image.
    cat_ids = dict(re.findall(
        r"build:\s*AOJITBuild\(file:\s*\"(aot_[^\"]+\.S)\",\s*buildId:\s*\"([0-9a-f]+)\"",
        read(VIEW)))
    for path in files:
        h = image_headers(path)
        if h["build_id"] and h["file"] in cat_ids and cat_ids[h["file"]] != h["build_id"]:
            msg = (f"{h['file']}: catalog build-id {cat_ids[h['file']][:8]}… disagrees "
                   f"with image header {h['build_id'][:8]}… (run "
                   f"scripts/r10_sync_aojit_catalog.py)")
            if args.strict_catalog:
                chk(msg, False)
            else:
                print("WARN " + msg)

    print()
    if failures:
        print(f"{failures} FAILURE(S)")
        return 1
    print("ALL AOJIT image checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
