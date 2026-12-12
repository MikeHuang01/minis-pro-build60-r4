#!/usr/bin/env python3
"""Build-60 repair patch for the supplied Minis Pro r2 IPA.

This is intentionally narrow and refuses unknown binaries:
* fix the verified ConcurrentTools messages[blockIdx] index mix-up.

The r2 binary already contains its AirDrop swizzle; this patch deliberately
leaves that private-method ABI unchanged. The maintainable Swift build excludes
AirDrop on affected iOS releases.
"""
from __future__ import annotations
import argparse, hashlib, os, plistlib, shutil, struct, subprocess, tempfile, zipfile

BASE = 0x100000000
MAIN = "Payload/Minis.app/Minis"
# This r2 release already carries an AirDrop swizzle; do not rewrite its
# private-method ABI in the prebuilt binary. AirDrop is safely excluded by the
# maintainable Swift share policy in the source build.
PATCHES = [
    (0x1006929B4 - BASE, 0xAA1703E0, 0xAA1A03E0,
     "ConcurrentTools: messages[blockIdx] -> messages[msgIdx]"),
]


def die(message: str) -> None:
    raise SystemExit("error: " + message)


def patch_binary(data: bytearray) -> list[str]:
    applied = []
    for off, old, new, label in PATCHES:
        got, = struct.unpack_from("<I", data, off)
        if got == new:
            applied.append(label + " (already patched)")
        elif got == old:
            struct.pack_into("<I", data, off, new)
            applied.append(label)
        else:
            die(f"{label}: unexpected {got:#x} at file offset {off:#x}")
    return applied


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--input", required=True)
    ap.add_argument("--output", required=True)
    ap.add_argument("--no-sign", action="store_true", help="leave patched executable unsigned")
    ap.add_argument("--entitlements", default=os.path.join(os.path.dirname(__file__), "entitlements.plist"))
    args = ap.parse_args()
    if os.path.abspath(args.input) == os.path.abspath(args.output):
        die("input and output must differ")
    with zipfile.ZipFile(args.input) as zin:
        names = zin.namelist()
        if MAIN not in names:
            die("expected build-60 Payload/Minis.app/Minis")
        info = plistlib.loads(zin.read("Payload/Minis.app/Info.plist"))
        if info.get("CFBundleIdentifier") != "com.openminis.app":
            die("unexpected bundle identifier")
        binary = bytearray(zin.read(MAIN))
        if len(binary) < 0x1015E4800 - BASE:
            die("main binary is shorter than the verified build-60 layout")
        before = hashlib.sha256(binary).hexdigest()
        applied = patch_binary(binary)
        if not args.no_sign:
            ldid = shutil.which("ldid") or shutil.which("/var/jb/usr/bin/ldid")
            if not ldid:
                die("ldid not found; pass --no-sign for a sideloading signer")
            with tempfile.TemporaryDirectory(prefix="minis-r3-sign-") as td:
                executable = os.path.join(td, "Minis")
                with open(executable, "wb") as f:
                    f.write(binary)
                cmd = [ldid]
                if os.path.isfile(args.entitlements):
                    cmd.append("-S" + args.entitlements)
                cmd.append(executable)
                signed = subprocess.run(cmd, capture_output=True, text=True)
                if signed.returncode != 0:
                    die("ldid failed: " + (signed.stderr.strip() or str(signed.returncode)))
                with open(executable, "rb") as f:
                    binary = bytearray(f.read())
        temp = args.output + ".tmp"
        with zipfile.ZipFile(temp, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as zout:
            for zi in zin.infolist():
                payload = bytes(binary) if zi.filename == MAIN else (b"" if zi.is_dir() else zin.read(zi.filename))
                nzi = zipfile.ZipInfo(zi.filename, date_time=zi.date_time)
                nzi.compress_type = zi.compress_type if zi.filename != MAIN else zipfile.ZIP_STORED
                nzi.external_attr = zi.external_attr
                nzi.internal_attr = zi.internal_attr
                nzi.create_system = zi.create_system
                nzi.create_version = zi.create_version
                nzi.extract_version = zi.extract_version
                nzi.flag_bits = zi.flag_bits & ~0x8
                zout.writestr(nzi, payload)
        os.replace(temp, args.output)
    with zipfile.ZipFile(args.output) as z:
        if z.testzip() is not None or z.read(MAIN) != bytes(binary):
            die("output ZIP verification failed")
    print("input_sha256=" + hashlib.sha256(open(args.input, "rb").read()).hexdigest())
    print("binary_before_sha256=" + before)
    print("binary_after_sha256=" + hashlib.sha256(binary).hexdigest())
    for item in applied:
        print("patched=" + item)
    print("output=" + os.path.abspath(args.output))
    if not args.no_sign:
        print("signed_executable=ldid pseudo-sign with supplied entitlements")


if __name__ == "__main__":
    main()
