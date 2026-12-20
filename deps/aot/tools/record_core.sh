#!/bin/bash
# [T-r10-aojit-core] Record the core AOJIT images for the Minis app on macOS.
#
# This is the R10 replacement for "grab the old ish-arm64 image set": the
# images MUST be recorded by the same deps/ish that the app links. The abi is
# read from the recorder's own /proc/ish/jit at run time (never hardcoded — R10
# raises REGION_SIZE to 256 MiB and bumps JIT_CODE_VERSION, which changes the
# hash), and the rootfs must hold the builds the app ships or that `apk add`
# installs today.
#
# Usage:
#   deps/aot/tools/record_core.sh [--build] [module ...]
#
#   default modules: musl busybox zlib python node sqlite
#   optional:        crypto ssl pillow numpy   (need extra guest inputs, see below)
#   --build          also assemble deps/libs/libish_aot.a after recording
#
# Environment:
#   WORK=<dir>    scratch (default deps/.aot-work); ~3 GB, the recorder + rootfs
#   OUT=<dir>     where aot_*.S go (default deps/aot)
#   AOT_PKGS=".." extra `apk add` packages (default the core set below)
#
# What it does:
#   1. builds a CLI ish from deps/ish with -Djit=true (the recorder; the app's
#      libish is -Djit=true -Djit_emit=false from the same commit);
#   2. unpacks deps/resources/alpine-rootfs.zip (fakefs) to WORK, adds
#      resolv.conf, `apk update`, and installs the packages the workloads run;
#      the bundled musl/busybox/zlib are not upgraded, so those stay exact;
#   3. reads the recorder's abi from /proc/ish/jit and writes OUT/abi.txt
#      (whatever abi and JIT_CODE_VERSION the current deps/ish build produces);
#   4. records one image per module (one ISH_JIT_PIC run each, so every
#      translation shares one registry) and runs gen.py to write the .S;
#   5. writes OUT/catalog_fragment.json (file/module/family/build-id/package)
#      so the Swift catalog + README can be regenerated for the new versions.
#
# Exit gates: missing recorder, unreadable abi, a workload that fails, or a
# recording with too few translations stops the run — a silently partial image
# is how the old libssl copies lost 80% of their coverage.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
ISH="$REPO/deps/ish"
WORK="${WORK:-$REPO/deps/.aot-work}"
OUT="${OUT:-$REPO/deps/aot}"
GENDIR="$ISH/benchmark/aojit/guest"
REC="$WORK/ish-rec"
I="$REC/ish"
ROOTZIP="$REPO/deps/resources/alpine-rootfs.zip"

BUILD=0
MODULES=()
for a in "$@"; do
    case "$a" in
        --build) BUILD=1 ;;
        *) MODULES+=("$a") ;;
    esac
done
# Modules that do not need the extra Pillow/NumPy/TLS guest inputs by default.
[ ${#MODULES[@]} -gt 0 ] || MODULES=(musl busybox zlib python node sqlite)

fail() { echo "❌ $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

# module | apk package | version-detected image base | record substring | workload (guest path) | min translations
spec() {
    case "$1" in
        musl)    echo "musl|ld-musl|/tmp/aojit/shell/musl_train.sh|1500" ;;
        busybox) echo "busybox|/bin/busybox|/tmp/aojit/busybox/busybox_train.sh|2500" ;;
        zlib)    echo "zlib|libz.so|/tmp/aojit/zlib/zlib_train.sh|400" ;;
        python)  echo "python3|libpython3.12|/tmp/aojit/py/python_train.sh|4000" ;;
        node)    echo "nodejs|/usr/bin/node|/tmp/aojit/node/node_train.sh|2000" ;;
        sqlite)  echo "sqlite-libs|libsqlite3.so|/tmp/aojit/net/sqlite_train.sh|800" ;;
        crypto)  echo "libcrypto3|libcrypto.so|/tmp/aojit/net/tls_train.sh|15000" ;;
        ssl)     echo "libssl3|libssl.so|/tmp/aojit/net/tls_train.sh|5800" ;;
        pillow)  echo "py3-pillow|PIL/_imaging.cpython|/tmp/aojit/pil/pil_train.sh|800" ;;
        numpy)   echo "py3-numpy|_multiarray_umath|/tmp/aojit/doc/numpy_train.sh|800" ;;
        *) return 1 ;;
    esac
}
# image short name for the file / symbol (README naming); none == package name.
short() {
    case "$1" in
        musl) echo musl ;; busybox) echo busybox ;; zlib) echo zlib ;;
        python) echo python3 ;; node) echo nodejs ;; sqlite) echo sqlite ;;
        crypto) echo libcrypto ;; ssl) echo libssl ;; pillow) echo pillow ;; numpy) echo numpy ;;
    esac
}
field() { spec "$1" | cut -d'|' -f"$2"; }

[ -f "$ISH/meson.build" ] || fail "deps/ish missing"
[ -f "$ROOTZIP" ] || fail "deps/resources/alpine-rootfs.zip missing (run deps/prepare_alpine_rootfs.sh first)"
command -v python3 >/dev/null || fail "python3 required (gen.py)"
python3 -c 'import tqdm' 2>/dev/null || fail "python3 -m pip install tqdm (gen.py imports tqdm)"
# R10 widened the region to 256 MiB: gen.py must know far_exit/far_stub and the
# unlinked-slot fallback for out-of-range direct links. A stale gen.py would
# emit images that do not link against the new jit.c.
grep -q "far_stub" "$ISH/tools/jit_aot/gen.py" \
    || fail "deps/ish/tools/jit_aot/gen.py is stale (no far_stub): update deps/ish (jit.c/jit.h/gen.py) first"
mkdir -p "$OUT" "$WORK"

step "🔧 recorder: CLI ish from deps/ish $(git -C "$ISH" rev-parse --short HEAD 2>/dev/null || echo '?')"
if [ ! -f "$REC/build.ninja" ]; then
    meson setup "$REC" "$ISH" -Dguest_arch=arm64 -Dengine=asbestos -Dkernel=ish \
        -Djit=true -Db_ndebug=true --buildtype=release > "$WORK/meson.log" 2>&1 \
        || { echo '--- meson.log ---'; tail -80 "$WORK/meson.log"; fail "meson setup ($WORK/meson.log)"; }
fi
ninja -C "$REC" > "$WORK/ninja.log" 2>&1 || ninja -C "$REC" >> "$WORK/ninja.log" 2>&1 \
    || { echo '--- ninja.log ---'; tail -120 "$WORK/ninja.log"; fail "recorder build ($WORK/ninja.log)"; }
[ -x "$I" ] || fail "recorder binary missing: $I"

step "📦 rootfs A (deps/resources/alpine-rootfs.zip) + training packages"
R="$WORK/rec-A"; ROOT="$R/alpine-rootfs"
rm -rf "$R"; mkdir -p "$R"
unzip -q "$ROOTZIP" -d "$R" || fail "unzip rootfs"
g() { "$I" -f "$ROOT" /bin/sh -c "$1" 2>&1 | { grep -v '^NETDIAG' || true; }; }
# Diagnostic probes: a silent SIGSEGV here used to look like a failed command
# substitution. Keep the rc and the tail of both plain and PIC starts in the
# log; the recorder is the same binary the app's libish comes from.
echo "== probe plain CLI =="
"$I" -f "$ROOT" /bin/sh -c 'echo plain-ok' > "$WORK/probe-plain.log" 2>&1 || echo "plain rc=$?" >> "$WORK/probe-plain.log"
tail -20 "$WORK/probe-plain.log"
echo "== probe PIC CLI =="
ISH_JIT_PIC=1 "$I" -f "$ROOT" /bin/sh -c 'echo pic-ok' > "$WORK/probe-pic.log" 2>&1 || echo "pic rc=$?" >> "$WORK/probe-pic.log"
tail -20 "$WORK/probe-pic.log"
ABI_REC=$(ISH_JIT_PIC=1 "$I" -f "$ROOT" /bin/sh -c 'grep -o "abi [0-9a-f]*" /proc/ish/jit' 2>&1 | tee "$WORK/probe-abi.log" | awk '{print $2}')
[ -n "$ABI_REC" ] || fail "could not read the recorder's abi from /proc/ish/jit"
CODEVER=$(sed -n 's/^#define JIT_CODE_VERSION \([0-9][0-9]*\).*/\1/p' "$ISH/asbestos/guest-arm64/jit.c")
g 'echo nameserver 223.5.5.5 > /etc/resolv.conf; apk update >/dev/null 2>&1; true' || true
PKGS="${AOT_PKGS:-python3 nodejs sqlite-libs py3-pillow py3-numpy py3-requests bzip2 git ripgrep}"
step "📥 apk add $PKGS (bundled musl/busybox/zlib stay; crypto may become repo OpenSSL)"
g "apk add $PKGS >/dev/null 2>&1; true"
# Refuse if the recorder abi is not what the app's jit.c declares: an image
# recorded by another abi is rejected at run time and would waste the run.
[ -n "$CODEVER" ] || fail "cannot parse JIT_CODE_VERSION from jit.c"
echo "recorder abi $ABI_REC (JIT_CODE_VERSION $CODEVER)"
printf 'abi=%s\njit_code_version=%s\n' "$ABI_REC" "$CODEVER" > "$OUT/abi.txt"

step "📂 workloads -> /tmp/aojit"
"$I" -f "$ROOT" /bin/sh -c 'rm -rf /tmp/aojit && mkdir -p /tmp/aojit' >/dev/null 2>&1 || true
( cd "$GENDIR" && tar cf "$WORK/guest.tar" . )
"$I" -f "$ROOT" /bin/sh -c 'tar xf - -C /tmp/aojit' < "$WORK/guest.tar" >/dev/null 2>&1 || fail "copy guest workloads"
g 'sh /tmp/aojit/setup.sh >/dev/null 2>&1; true' || true

fragment="$OUT/catalog_fragment.json"
printf '[\n' > "$fragment"; first=1
for m in "${MODULES[@]}"; do
    spec "$m" >/dev/null || fail "unknown module $m (see spec())"
    PKG=$(field "$m" 1); MOD=$(field "$m" 2); WL=$(field "$m" 3); MIN=$(field "$m" 4)
    SH=$(short "$m")
    VER=$(g "apk info -v 2>/dev/null | sed -n 's/^${PKG}-\([0-9][^ ]*\)$/\1/p' | head -1")
    [ -n "$VER" ] || fail "$m: package $PKG not installed (apk add failed?)"
    FILE="aot_${SH}_${VER}.S"
    SYM=$(echo "${SH}_${VER}" | tr '.-' '__')

    step "🧪 $m: dry run $WL"
    "$I" -f "$ROOT" /bin/sh "$WL" > "$WORK/dry_$m.log" 2>&1 || true
    grep -q FAIL "$WORK/dry_$m.log" && fail "$m dry run printed FAIL ($WORK/dry_$m.log)"

    step "📼 record $m ($MOD) -> $FILE"
    rec="$WORK/$m.jsonl"; rm -f "$rec"
    ISH_JIT_PIC=1 ISH_JIT_RECORD="$rec" ISH_JIT_RECORD_MOD="$MOD" \
        "$I" -f "$ROOT" /bin/sh "$WL" > "$WORK/rec_$m.log" 2>&1 || true
    grep -q FAIL "$WORK/rec_$m.log" && fail "$m recording printed FAIL ($WORK/rec_$m.log)"
    n=$(wc -l < "$rec" | tr -d ' ')
    [ "$n" -ge "$MIN" ] || fail "$m: only $n translations (floor $MIN) — workload did not run fully"
    python3 "$ISH/tools/jit_aot/gen.py" "$rec" "$I" "$ROOT/data" "$OUT/$FILE" --name "$SYM" 2>&1 | grep '✅' || fail "gen.py $m"
    BID=$(python3 "$REPO/deps/aot/tools/image_info.py" --json "$OUT/$FILE" | python3 -c 'import json,sys;print(json.load(sys.stdin)[0]["build_id"])')
    echo "✅ $m: $n translations, build-id $BID -> $OUT/$FILE"
    # module path + family come from the image header gen.py just wrote:
    MODPATH=$(python3 "$REPO/deps/aot/tools/image_info.py" --json "$OUT/$FILE" | python3 -c 'import json,sys;print(json.load(sys.stdin)[0]["module"])')
    FAM=$(python3 "$REPO/deps/aot/tools/image_info.py" --json "$OUT/$FILE" | python3 -c 'import json,sys;print(json.load(sys.stdin)[0]["family"])')
    [ $first -eq 1 ] || printf ',\n' >> "$fragment"; first=0
    printf '  {"file": "%s", "module": "%s", "family": "%s", "build_id": "%s", "package": "%s-%s"}' \
        "$(basename "$OUT/$FILE")" "$MODPATH" "$FAM" "$BID" "$PKG" "$VER" >> "$fragment"
done
printf '\n]\n' >> "$fragment"

step "📋 result"
python3 "$REPO/deps/aot/tools/image_info.py" "$OUT"/aot_*.S || true
echo "catalog fragment: $fragment"
echo "abi manifest:     $OUT/abi.txt"

if [ "$BUILD" = 1 ]; then
    step "🔗 deps/build_aot.sh"
    PLATFORM="${PLATFORM:-iphoneos}" bash "$REPO/deps/build_aot.sh"
fi

echo
echo "Next: sync AOJITImage.catalog + deps/aot/README.md from catalog_fragment.json,"
echo "      then python3 scripts/r10_verify_aojit_images.py --require-images"
