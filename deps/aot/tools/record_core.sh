#!/bin/bash
# [T-r10-aojit-core] [T-r12-aojit-25] Record ALL 25 AOJIT images for the Minis
# app on macOS (the R11 build only linked 6 of them).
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
#   default modules (25, all AOJITImage.catalog rows):
#     pcre2 ssh scp py_json py_hashlib py_blake2 py_struct py_datetime
#     py_binascii py_math py_zlib py_socket py_select pillow webp jpeg
#     crypto ssl numpy musl busybox zlib python node sqlite
#   --build          also assemble deps/libs/libish_aot.a after recording
#
# Environment:
#   WORK=<dir>       scratch (default deps/.aot-work); ~5-6 GB, the recorder + rootfs
#   OUT=<dir>        where aot_*.S go (default deps/aot)
#   AOT_PKGS=".."    extra/override `apk add` packages (default: everything below)
#   AOT_SSH_PORT=N   loopback port for the local sshd (default 2222)
#
# What it does:
#   1. builds a CLI ish from deps/ish with -Djit=true (the recorder; the app's
#      libish is -Djit=true -Djit_emit=false from the same commit);
#   2. unpacks deps/resources/alpine-rootfs.zip (fakefs) to WORK, adds
#      resolv.conf, `apk update`, and installs the packages the workloads run;
#      the bundled musl/busybox/zlib and libcrypto3/libssl3 are not upgraded
#      (never install the `openssl` CLI: it would pull repo OpenSSL 3.3.7 over
#      the bundled 3.3.2-r4), so those stay exact;
#   3. reads the recorder's abi from /proc/ish/jit and writes OUT/abi.txt
#      (whatever abi and JIT_CODE_VERSION the current deps/ish build produces);
#   4. stages the guest workloads + host-made throwaway TLS certificates
#      (rsa/ec for localhost), then records one image per module (one
#      ISH_JIT_PIC run each, so every translation shares one registry) and
#      runs gen.py to write the .S;
#      * ISH_JIT_RECORD_MOD is a plain substring of the module's guest path:
#        pcre2 uses libpcre2-8.so, ssh /usr/bin/ssh, scp /usr/bin/scp, the
#        Python extensions lib-dynload/<name>.cpython-312 (so `math` cannot
#        also match _multiarray_umath / cmath), libwebp.libwebp.so, libjpeg.so,
#        PIL/_imaging.cpython, _multiarray_umath;
#      * ssh/scp need a real sshd: it runs in a second ish on a copy of the
#        fakefs rootfs (guest/ssh/server.sh, 127.0.0.1:$AOT_SSH_PORT); sftp-mode
#        scp also needs openssh-sftp-server;
#      * pillow/webp/jpeg use pil_train.sh (inputs made by setup.sh);
#      * numpy runs deps/aot/workloads/numpy_train.sh: the upstream pandas /
#        PDF / PPT pipeline when py3-pandas+matplotlib+reportlab+pptx import,
#        then always the numpy-only core workload (so the image never depends
#        on pip/network);
#   5. writes OUT/catalog_fragment.json (file/module/family/build-id/package)
#      so the Swift catalog + README can be regenerated for the new versions.
#
# Exit gates: missing recorder, unreadable abi, a workload that fails (FAIL in
# its log or a missing ok marker), too few translations, a broken image header,
# or a failing gen.py stops the run — a silently partial image is how the old
# libssl copies lost 80% of their coverage.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
ISH="$REPO/deps/ish"
WORK="${WORK:-$REPO/deps/.aot-work}"
OUT="${OUT:-$REPO/deps/aot}"
GENDIR="$ISH/benchmark/aojit/guest"
REC="$WORK/ish-rec"
I="$REC/ish"
ROOTZIP="$REPO/deps/resources/alpine-rootfs.zip"
SSH_PORT="${AOT_SSH_PORT:-2222}"
SSHD_PID=""

BUILD=0
MODULES=()
for a in "$@"; do
    case "$a" in
        --build) BUILD=1 ;;
        *) MODULES+=("$a") ;;
    esac
done
# All 25 catalog rows. New/riskier modules first (quick feedback), the six
# proven core images last.
[ ${#MODULES[@]} -gt 0 ] || MODULES=(pcre2 ssh scp py_json py_hashlib py_blake2 py_struct py_datetime py_binascii py_math py_zlib py_socket py_select pillow webp jpeg crypto ssl numpy musl busybox zlib python node sqlite)

fail() { echo "❌ $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }
cleanup() {
    if [ -n "${SSHD_PID:-}" ]; then
        kill "$SSHD_PID" 2>/dev/null || true
        wait "$SSHD_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

# module | apk package | module-path substring for ISH_JIT_RECORD_MOD | workload
# (guest path) | min translations (incl. the header line) | required ok markers
spec() {
    case "$1" in
        musl)    echo "musl|ld-musl|/tmp/aojit/shell/musl_train.sh|1500|" ;;
        busybox) echo "busybox|/bin/busybox|/tmp/aojit/busybox/busybox_train.sh|2500|" ;;
        zlib)    echo "zlib|libz.so|/tmp/aojit/zlib/zlib_train.sh|400|" ;;
        python)  echo "python3|libpython3.12|/tmp/aojit/py/python_train.sh|4000|" ;;
        node)    echo "nodejs|/usr/bin/node|/tmp/aojit/node/node_train.sh|2000|" ;;
        sqlite)  echo "sqlite-libs|libsqlite3.so|/tmp/aojit/net/sqlite_train.sh|800|sqlite-train-ok" ;;
        crypto)  echo "libcrypto3|libcrypto.so|/tmp/aojit/net/tls_train.sh|15000|tls-train-ok agent-cold-ok" ;;
        ssl)     echo "libssl3|libssl.so|/tmp/aojit/net/tls_train.sh|5800|tls-train-ok agent-cold-ok" ;;
        pillow)  echo "py3-pillow|PIL/_imaging.cpython|/tmp/aojit/pil/pil_train.sh|800|trained" ;;
        webp)    echo "libwebp|libwebp.so|/tmp/aojit/pil/pil_train.sh|200|trained" ;;
        jpeg)    echo "libjpeg-turbo|libjpeg.so|/tmp/aojit/pil/pil_train.sh|200|trained" ;;
        numpy)   echo "py3-numpy|_multiarray_umath|/tmp/aojit/minis/numpy_train.sh|800|numpy-train-ok" ;;
        pcre2)   echo "pcre2|libpcre2-8.so|/tmp/aojit/minis/pcre_train.sh|4100|pcre-train-ok" ;;
        ssh)     echo "openssh-client-default|/usr/bin/ssh|/tmp/aojit/ssh/ssh_train.sh|500|ssh-train-ok" ;;
        scp)     echo "openssh-client-common|/usr/bin/scp|/tmp/aojit/ssh/ssh_train.sh|150|ssh-train-ok" ;;
        py_json)     echo "python3|lib-dynload/_json.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_hashlib)  echo "python3|lib-dynload/_hashlib.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_blake2)   echo "python3|lib-dynload/_blake2.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_struct)   echo "python3|lib-dynload/_struct.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_datetime) echo "python3|lib-dynload/_datetime.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_binascii) echo "python3|lib-dynload/binascii.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_math)     echo "python3|lib-dynload/math.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_zlib)     echo "python3|lib-dynload/zlib.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_socket)   echo "python3|lib-dynload/_socket.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        py_select)   echo "python3|lib-dynload/select.cpython-312|/tmp/aojit/pyext/pyext_train.sh|100|pyext-train-ok" ;;
        *) return 1 ;;
    esac
}
# image short name for the file / symbol (README naming); must be the exact
# aot_<short>_ prefix scripts/r10_sync_aojit_catalog.py matches in the catalog.
short() {
    case "$1" in
        musl) echo musl ;; busybox) echo busybox ;; zlib) echo zlib ;;
        python) echo python3 ;; node) echo nodejs ;; sqlite) echo sqlite ;;
        crypto) echo libcrypto ;; ssl) echo libssl ;; pillow) echo pillow ;;
        webp) echo libwebp ;; jpeg) echo libjpeg ;; numpy) echo numpy ;;
        pcre2) echo pcre2 ;; ssh) echo ssh ;; scp) echo scp ;;
        py_json) echo py_json ;; py_hashlib) echo py_hashlib ;; py_blake2) echo py_blake2 ;;
        py_struct) echo py_struct ;; py_datetime) echo py_datetime ;; py_binascii) echo py_binascii ;;
        py_math) echo py_math ;; py_zlib) echo py_zlib ;; py_socket) echo py_socket ;;
        py_select) echo py_select ;;
    esac
}
field() { spec "$1" | cut -d'|' -f"$2"; }

[ -f "$ISH/meson.build" ] || fail "deps/ish missing"
[ -f "$ROOTZIP" ] || fail "deps/resources/alpine-rootfs.zip missing (run deps/prepare_alpine_rootfs.sh first)"
command -v python3 >/dev/null || fail "python3 required (gen.py)"
python3 -c 'import tqdm' 2>/dev/null || fail "python3 -m pip install tqdm (gen.py imports tqdm)"
command -v openssl >/dev/null || fail "openssl CLI required on the host to make the localhost TLS certificates"
# R10 widened the region to 256 MiB: gen.py must know far_exit/far_stub and the
# unlinked-slot fallback for out-of-range direct links. A stale gen.py would
# emit images that do not link against the new jit.c.
grep -q "far_stub" "$ISH/tools/jit_aot/gen.py" \
    || fail "deps/ish/tools/jit_aot/gen.py is stale (no far_stub): update deps/ish (jit.c/jit.h/gen.py) first"
mkdir -p "$OUT" "$WORK"

WANT_SSH=0; WANT_NUMPY=0
for m in "${MODULES[@]}"; do
    spec "$m" >/dev/null || fail "unknown module $m (see spec())"
    case "$m" in ssh|scp) WANT_SSH=1 ;; numpy) WANT_NUMPY=1 ;; esac
done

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
[ -n "$CODEVER" ] || fail "cannot parse JIT_CODE_VERSION from jit.c"
g 'echo nameserver 223.5.5.5 > /etc/resolv.conf; apk update >/dev/null 2>&1; true' || true
# Default package set for all 25 images:
#  - pcre2 / openssh (meta: client-default + client-common + keygen + server +
#    sftp-server) are needed by pcre2 / ssh / scp; the SFTP-mode scp of OpenSSH
#    9.x needs /usr/lib/ssh/sftp-server or it prints SCPFAIL;
#  - py3-pandas / py3-matplotlib / py3-reportlab / py3-lxml / py3-pip are for
#    the upstream numpy doc pipeline (python-pptx is installed with pip below);
#  - never add `openssl` here: it upgrades bundled libcrypto3/libssl3.
PKGS="${AOT_PKGS:-python3 nodejs sqlite-libs py3-pillow py3-numpy py3-requests bzip2 git ripgrep pcre2 openssh py3-pandas py3-matplotlib py3-reportlab py3-lxml py3-pip}"
step "📥 apk add $PKGS (bundled musl/busybox/zlib/libcrypto3/libssl3 stay)"
g "apk add $PKGS > /tmp/apk-add.log 2>&1; rc=\$?; echo apk-add-rc=\$rc; [ \$rc -eq 0 ] || tail -20 /tmp/apk-add.log; true"
if [ "$WANT_NUMPY" = 1 ]; then
    # Best effort: numpy_train.sh falls back to the numpy-only core workload
    # when python-pptx (or pandas/matplotlib/reportlab) is not importable.
    g 'python3 -m pip install --break-system-packages --no-cache-dir --disable-pip-version-check --retries 2 --timeout 60 python-pptx > /tmp/pip-pptx.log 2>&1; echo pip-pptx-rc=$?; tail -2 /tmp/pip-pptx.log; true'
    g 'python3 -c "import pandas, matplotlib, reportlab, pptx; print(\"doc-deps-ok\")" 2>&1 | tail -1; true'
fi
# Refuse if the parcel abi is not what the app's jit.c declares: an image
# recorded by another abi is rejected at run time and would waste the run.
echo "recorder abi $ABI_REC (JIT_CODE_VERSION $CODEVER)"
printf 'abi=%s\njit_code_version=%s\n' "$ABI_REC" "$CODEVER" > "$OUT/abi.txt"

step "📂 workloads -> /tmp/aojit (+ host-made TLS certificates)"
STAGE="$WORK/guest-stage"; rm -rf "$STAGE"; mkdir -p "$STAGE/minis"
cp -R "$GENDIR"/. "$STAGE/"
cp "$REPO"/deps/aot/workloads/* "$STAGE/minis/"
( cd "$STAGE" && tar cf "$WORK/guest.tar" . )
"$I" -f "$ROOT" /bin/sh -c 'rm -rf /tmp/aojit && mkdir -p /tmp/aojit && tar xf - -C /tmp/aojit' < "$WORK/guest.tar" >/dev/null 2>&1 || fail "copy guest workloads"

# Throwaway localhost certificates, made on the host (the guest has no openssl
# CLI). `-config` + `-extensions` works with both macOS LibreSSL and OpenSSL.
CERTDIR="$WORK/certs"; rm -rf "$CERTDIR"; mkdir -p "$CERTDIR"
cat > "$WORK/certs.cnf" <<'EOF'
[req]
default_md = sha256
distinguished_name = dn
prompt = no
[dn]
CN = localhost
[v3_rsa]
basicConstraints = critical,CA:TRUE
keyUsage = critical,digitalSignature,keyEncipherment,keyCertSign
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,IP:127.0.0.1
[v3_ec]
basicConstraints = critical,CA:TRUE
keyUsage = critical,digitalSignature,keyCertSign
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,IP:127.0.0.1
EOF
make_cert() { # <kind> <v3 section>
    local kind="$1" sec="$2"
    if [ "$kind" = rsa ]; then
        openssl genrsa -out "$CERTDIR/rsa.key" 2048 >> "$WORK/openssl.log" 2>&1
    else
        openssl ecparam -name prime256v1 -genkey -noout -out "$CERTDIR/ec.key" >> "$WORK/openssl.log" 2>&1
    fi
    openssl req -x509 -new -key "$CERTDIR/$kind.key" -out "$CERTDIR/$kind.crt" -days 365 \
        -config "$WORK/certs.cnf" -extensions "$sec" >> "$WORK/openssl.log" 2>&1
}
: > "$WORK/openssl.log"
make_cert rsa v3_rsa || { cat "$WORK/openssl.log"; fail "openssl rsa certificate"; }
make_cert ec v3_ec || { cat "$WORK/openssl.log"; fail "openssl ec certificate"; }
( cd "$CERTDIR" && tar cf "$WORK/certs.tar" rsa.key rsa.crt ec.key ec.crt )
"$I" -f "$ROOT" /bin/sh -c 'tar xf - -C /tmp/aojit/net && cd /tmp/aojit/net && cat /etc/ssl/certs/ca-certificates.crt rsa.crt ec.crt > ca_bundle.pem && echo certs-staged' < "$WORK/certs.tar" 2>&1 | { grep -v '^NETDIAG' || true; } | grep -q certs-staged || fail "stage TLS certificates in guest"
g 'sh /tmp/aojit/setup.sh >/tmp/setup.log 2>&1; echo setup-rc=$?; tail -2 /tmp/setup.log; true' || true
g 'test -s /tmp/aojit/net/rsa.crt && test -s /tmp/aojit/net/ec.crt && test -s /tmp/aojit/net/ca_bundle.pem && test -s /tmp/aojit/net/rsa.key && echo tls-certs-ok' | grep -q tls-certs-ok || fail "TLS certificates missing in guest (/tmp/aojit/net)"
g 'ls /tmp/aojit/pil/train/*.png >/dev/null 2>&1 && echo pil-inputs-ok' | grep -q pil-inputs-ok || { g 'cat /tmp/setup.log | tail -20; true'; fail "Pillow training inputs missing (/tmp/aojit/pil/train/*.png): setup.sh failed?"; }

fragment="$OUT/catalog_fragment.json"
printf '[\n' > "$fragment"; first=1
for m in "${MODULES[@]}"; do
    PKG=$(field "$m" 1); MOD=$(field "$m" 2); WL=$(field "$m" 3); MIN=$(field "$m" 4); OKS=$(field "$m" 5)
    SH=$(short "$m")
    VER=$(g "apk info -v 2>/dev/null | sed -n 's/^${PKG}-\([0-9][^ ]*\)\$/\1/p' | head -1")
    [ -n "$VER" ] || fail "$m: package $PKG not installed (apk add failed? see /tmp/apk-add.log)"
    FILE="aot_${SH}_${VER}.S"
    SYM=$(echo "${SH}_${VER}" | tr '.-' '__')

    if [ "$m" = ssh ] || [ "$m" = scp ]; then
        if [ -z "${SSHD_PID:-}" ]; then
            step "🔐 ssh client keys + local sshd (second ish on a fakefs rootfs copy)"
            "$I" -f "$ROOT" /bin/sh /tmp/aojit/ssh/keys.sh > "$WORK/client_pubkeys.raw" 2> "$WORK/ssh_keys.log" \
                || { cat "$WORK/ssh_keys.log"; fail "ssh keys setup (guest/ssh/keys.sh)"; }
            grep '^ssh-' "$WORK/client_pubkeys.raw" > "$WORK/client_pubkeys.txt" || { cat "$WORK/client_pubkeys.raw"; fail "keys.sh printed no public keys"; }
            SRV_ROOT="$WORK/rec-S/alpine-rootfs"
            rm -rf "$WORK/rec-S"; mkdir -p "$WORK/rec-S"
            cp -R "$ROOT" "$SRV_ROOT" || fail "copy rootfs for sshd"
            "$I" -f "$SRV_ROOT" /bin/sh /tmp/aojit/ssh/server.sh "$SSH_PORT" < "$WORK/client_pubkeys.txt" > "$WORK/sshd.log" 2>&1 &
            SSHD_PID=$!
            n=0; ready=0
            while [ "$n" -lt 240 ]; do
                if grep -q 'Server listening' "$WORK/sshd.log" 2>/dev/null || { command -v nc >/dev/null 2>&1 && nc -z 127.0.0.1 "$SSH_PORT" >/dev/null 2>&1; }; then
                    ready=1; break
                fi
                kill -0 "$SSHD_PID" 2>/dev/null || break
                sleep 0.5; n=$((n + 1))
            done
            if [ "$ready" != 1 ]; then
                echo '--- sshd.log ---'; tail -40 "$WORK/sshd.log" || true
                fail "sshd (guest/ssh/server.sh) did not listen on 127.0.0.1:$SSH_PORT"
            fi
            export AOJIT_SSH="127.0.0.1:$SSH_PORT"
            echo "sshd listening on 127.0.0.1:$SSH_PORT (pid $SSHD_PID)"
        fi
    fi

    step "🧪 $m: dry run $WL"
    "$I" -f "$ROOT" /bin/sh "$WL" > "$WORK/dry_$m.log" 2>&1 || true
    grep -q FAIL "$WORK/dry_$m.log" && { tail -30 "$WORK/dry_$m.log"; fail "$m dry run printed FAIL ($WORK/dry_$m.log)"; }
    for k in $OKS; do
        grep -q "$k" "$WORK/dry_$m.log" || { tail -30 "$WORK/dry_$m.log"; fail "$m dry run missing '$k' ($WORK/dry_$m.log)"; }
    done

    step "📼 record $m ($MOD) -> $FILE"
    rec="$WORK/$m.jsonl"; rm -f "$rec"
    ISH_JIT_PIC=1 ISH_JIT_RECORD="$rec" ISH_JIT_RECORD_MOD="$MOD" \
        "$I" -f "$ROOT" /bin/sh "$WL" > "$WORK/rec_$m.log" 2>&1 || true
    grep -q FAIL "$WORK/rec_$m.log" && { tail -30 "$WORK/rec_$m.log"; fail "$m recording printed FAIL ($WORK/rec_$m.log)"; }
    for k in $OKS; do
        grep -q "$k" "$WORK/rec_$m.log" || { tail -30 "$WORK/rec_$m.log"; fail "$m recording missing '$k' ($WORK/rec_$m.log)"; }
    done
    [ -f "$rec" ] || { tail -30 "$WORK/rec_$m.log"; fail "$m: recorder wrote no recording ($WORK/rec_$m.log)"; }
    n=$(wc -l < "$rec" | tr -d ' ')
    [ "$n" -ge "$MIN" ] || fail "$m: only $n translations (floor $MIN) — workload did not run fully"
    if ! python3 "$ISH/tools/jit_aot/gen.py" "$rec" "$I" "$ROOT/data" "$OUT/$FILE" --name "$SYM" > "$WORK/gen_$m.log" 2>&1; then
        echo '--- gen.py log ---'; tail -40 "$WORK/gen_$m.log"; fail "gen.py $m"
    fi
    grep '✅' "$WORK/gen_$m.log" || fail "gen.py $m produced no success line ($WORK/gen_$m.log)"
    rm -f "$rec"   # 25 recordings would otherwise add GBs to the runner disk
    INFO=$(python3 "$REPO/deps/aot/tools/image_info.py" --json "$OUT/$FILE")
    BID=$(printf '%s' "$INFO" | python3 -c 'import json,sys;print(json.load(sys.stdin)[0]["build_id"] or "")')
    MODPATH=$(printf '%s' "$INFO" | python3 -c 'import json,sys;print(json.load(sys.stdin)[0]["module"] or "")')
    FAM=$(printf '%s' "$INFO" | python3 -c 'import json,sys;print(json.load(sys.stdin)[0]["family"] or "")')
    [ -n "$BID" ] && [ -n "$MODPATH" ] && [ -n "$FAM" ] || fail "$m: image header incomplete in $OUT/$FILE"
    echo "✅ $m: $n translations, build-id $BID -> $OUT/$FILE"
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
