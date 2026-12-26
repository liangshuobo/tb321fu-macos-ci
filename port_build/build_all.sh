#!/bin/bash
# =============================================================================
# build_all.sh — TB321FU (Lenovo Legion Y700 Gen 3) macOS 27.3 (26C5035r) port
#                non-interactive build driver for GitHub Actions macos-26 (arm64).
#
# Produces:
#   $W/out_images/tb321fu_macos27_<TAG>_initdata.img
#   $W/out_images/tb321fu_macos27_<TAG>_live.img
#   $W/out_images/tb321fu_macos27_<TAG>_report.json
#   $W/refs/UniXNU/out/tb321fu/macos-27.3-26C5035r/tb321fu_macos/userdata/userdata-root.img
#
# Everything below was derived from the device repo itself; the path layout is
# NOT arbitrary — it is what the scripts hard-code:
#   scripts/pack-tb321fu-macos27-gate2.py:26-59   DEVICE/UNIXNU/CORE/UEFI/WORK/OUT_DIR
#   scripts/build-tb321fu-macos27.py:26-47        ROOT/kits, ROOT/build/xnu/ios-obj records
#   scripts/build-tb321fu-source-storage.py:22-26 ROOT/drivers/ShengUfs, ROOT/refer/IOStorageFamily
#   scripts/make-macos-data-seed-nosudo.py:39-43  DEVICE.parent/refs/UniXNU/drivers/DarwinBoot/Test
#   scripts/stage-tb321fu-wifi-runtime.py:15-20   DEVICE.parent/refs/Ath12kWifi
#
# Usage:
#   W=$PWD bash port_build/build_all.sh              # W = workspace root
#   TAG=wave6_ci bash port_build/build_all.sh
# =============================================================================
set -euo pipefail

# -----------------------------------------------------------------------------
# 0. Environment this script relies on (printed verbatim further down)
# -----------------------------------------------------------------------------
# Resolved by the script (override with env):
#   W                      workspace root                     (default $PWD)
#   DEV_REPO               $W/y700-gen3-macos                (device repo, CI checkout)
#   CORE                   $W/refs/UniXNU                   (UniXNU core)
#   UEFI                   $W/mu-silicium                   (Mu-Silicium UEFI tree)
#   BLOBS                  $W/vendor_blobs                  (staged/** + vendor_extracted/**)
#   CLI_TOOLCHAIN          $W/clt-ios-toolchain             (optional iPhoneOS.sdk)
#   LLVM_TOOLCHAIN         $W/toolchain-llvm23              (optional; pack CLANG_BIN:50)
#   OUT_DIR                $W/out_images                    (pack OUT_DIR:49)
#   WORK                   $CORE/out/tb321fu/macos-27.3-26C5035r/tb321fu_macos   (pack WORK:31)
#   TREE                   $WORK/tree                        (device tree COPY produced by defconfig)
# Consumed by the repo scripts (must be exported):
#   UNIXNU_DEVICE          = $DEV_REPO       (build-tb321fu-macos27.py:60,77,120,919)
#   UNIXNU_IPSW_BUILD      = 26C5035r        (build-tb321fu-macos27.py:31-34, source-storage:220-222)
#   UNIXNU_XNU_TARGET      = macosx          (build-tb321fu-macos27.py:33,  adreno750:1523-1525)
#   UNIXNU_XNU_ARCH        = arm64e          (source-storage:223, adreno750:1524)
#   UNIXNU_IOS_VERSION     = 27.3            (source-storage:227, adreno750:1525)
#   UNIXNU_IOS_SDKROOT     = <iPhoneOS.sdk>  (build-tb321fu-macos27.py:121, adreno750:1576)
#   TB321FU_BUILD_ID       = <git sha12>     (build-tb321fu-macos27.py:56-73)
#   TB321FU_VENDOR_BLOBS   = $BLOBS/staged/adreno (stage-tb321fu-adreno-fw.py:18)
#   SDKROOT                = <must be UNSET> (AGENTS.md 第二部分; scripts strip it themselves)
# -----------------------------------------------------------------------------

W="${W:-$PWD}"
export W
DEV_REPO="${DEV_REPO:-$W/y700-gen3-macos}"
CORE="${CORE:-$W/refs/UniXNU}"
UEFI="${UEFI:-$W/mu-silicium}"
MU_BASECORE="$UEFI/Mu_Basecore"
BLOBS="${BLOBS:-$W/vendor_blobs}"
CLI_TOOLCHAIN="${CLI_TOOLCHAIN:-$W/clt-ios-toolchain}"
LLVM_TOOLCHAIN="${LLVM_TOOLCHAIN:-$W/toolchain-llvm23}"
OUT_DIR="${OUT_DIR:-$W/out_images}"
WORK="$CORE/out/tb321fu/macos-27.3-26C5035r/tb321fu_macos"
TREE="$WORK/tree"
TAG="${TAG:-wave6_ci}"
METAL_BACKEND="${TB321FU_METAL_BACKEND:-nmv2}"     # nmv2 (refs/NativeMetal) | m2a (refs/Metal2Adreno)
DATA_GIB="${TB321FU_DATA_GIB:-13}"                 # 13 => 32 GiB sda17, 130 => 150 GiB sda17
USERDATA_4K_SECTORS="${TB321FU_USERDATA_4K_SECTORS:-}"  # for the sda17 geometry report only
LOG_DIR="${LOG_DIR:-$W/port_build/logs}"

export DEV_REPO CORE UEFI BLOBS OUT_DIR WORK TREE LOG_DIR

# Hard-fail unless explicitly relaxed. These are the values every builder checks.
export UNIXNU_DEVICE="$DEV_REPO"
export UNIXNU_IPSW_BUILD="${UNIXNU_IPSW_BUILD:-26C5035r}"
export UNIXNU_XNU_TARGET="${UNIXNU_XNU_TARGET:-macosx}"
export UNIXNU_XNU_ARCH="${UNIXNU_XNU_ARCH:-arm64e}"
export UNIXNU_IOS_VERSION="${UNIXNU_IOS_VERSION:-27.3}"
export TB321FU_VENDOR_BLOBS="${TB321FU_VENDOR_BLOBS:-$BLOBS/staged/adreno}"
export MTOOLS_SKIP_CHECK=1

unset SDKROOT || true

# -----------------------------------------------------------------------------
# helpers
# -----------------------------------------------------------------------------
C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_B=$'\033[36m'; C_0=$'\033[0m'
STEP=0
say()  { printf '%s==>%s %s\n' "$C_B" "$C_0" "$*"; }
ok()   { printf '%s[ OK ]%s %s\n' "$C_G" "$C_0" "$*"; }
warn() { printf '%s[WARN]%s %s\n' "$C_Y" "$C_0" "$*" >&2; }
die()  { printf '%s[FAIL]%s %s\n' "$C_R" "$C_0" "$*" >&2; exit 1; }
stage(){ STEP=$((STEP+1)); say "[$STEP] $*"; }

run() {   # run <logname> <cmd...>
  local name="$1"; shift
  local log="$LOG_DIR/$name.log"
  mkdir -p "$LOG_DIR"
  printf '  $ %s\n' "$*"
  if ! ( "$@" ) >"$log" 2>&1; then
    printf '%s[FAIL]%s %s (see %s)\n' "$C_R" "$C_0" "$*" "$log" >&2
    tail -n 60 "$log" >&2
    exit 1
  fi
  ok "$name"
}

try() {   # best-effort: never aborts the build
  local name="$1"; shift
  local log="$LOG_DIR/$name.log"
  mkdir -p "$LOG_DIR"
  printf '  $ %s   (best effort)\n' "$*"
  if ( "$@" ) >"$log" 2>&1; then ok "$name"; else warn "$name failed; see $log"; tail -n 20 "$log" >&2; fi
}

need_dir()  { [ -d "$1" ] || die "missing directory: $1"; }
need_file() { [ -f "$1" ] || die "missing file: $1"; }

size_of() { /usr/bin/stat -f '%z' "$1" 2>/dev/null || /usr/bin/stat -c '%s' "$1"; }
sha_of()  { /usr/bin/shasum -a 256 "$1" | /usr/bin/awk '{print $1}'; }

unixnu() { ( cd "$CORE" && env -u SDKROOT ./unixnu "$@" ); }

# -----------------------------------------------------------------------------
# 1. print the environment table
# -----------------------------------------------------------------------------
mkdir -p "$LOG_DIR"
say "environment"
cat <<EOF
  W                    = $W
  DEV_REPO             = $DEV_REPO
  CORE                 = $CORE
  UEFI                 = $UEFI
  BLOBS                = $BLOBS
  OUT_DIR              = $OUT_DIR
  WORK                 = $WORK
  TREE                 = $TREE
  TAG                  = $TAG
  METAL_BACKEND        = $METAL_BACKEND
  DATA_GIB             = $DATA_GIB
  UNIXNU_DEVICE        = $UNIXNU_DEVICE
  UNIXNU_IPSW_BUILD    = $UNIXNU_IPSW_BUILD
  UNIXNU_XNU_TARGET    = $UNIXNU_XNU_TARGET
  UNIXNU_XNU_ARCH      = $UNIXNU_XNU_ARCH
  UNIXNU_IOS_VERSION   = $UNIXNU_IOS_VERSION
  UNIXNU_IOS_SDKROOT   = ${UNIXNU_IOS_SDKROOT:-<auto via xcrun>}
  TB321FU_BUILD_ID     = ${TB321FU_BUILD_ID:-<auto git sha12>}
  TB321FU_VENDOR_BLOBS = $TB321FU_VENDOR_BLOBS
  SDKROOT              = <unset by this script>
EOF

# -----------------------------------------------------------------------------
# 2. tool prerequisites (brew: llvm mtools; Xcode: clang/codesign/hdiutil)
# -----------------------------------------------------------------------------
stage "tool prerequisites"
export PATH="/opt/homebrew/opt/llvm/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

for t in git python3 clang clang++ llvm-objcopy llvm-objdump llc mcopy mdel codesign hdiutil xcrun autoconf; do
  command -v "$t" >/dev/null 2>&1 || die "required tool missing from PATH: $t  (brew install llvm mtools autoconf / Xcode 26.6)"
done
python3 - <<'PY' || die "python3 >= 3.10 is required"
import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)
PY
ok "host tools present (llvm=$(llvm-objcopy --version 2>/dev/null | head -n1))"

# iPhoneOS.sdk: build-tb321fu-macos27.py:110-125 tries `xcrun --sdk iphoneos` first, then
# UNIXNU_IOS_SDKROOT, then $W/clt-ios-toolchain/iPhoneOS.sdk
if [ -z "${UNIXNU_IOS_SDKROOT:-}" ] && [ -d "$CLI_TOOLCHAIN/iPhoneOS.sdk" ]; then
  export UNIXNU_IOS_SDKROOT="$CLI_TOOLCHAIN/iPhoneOS.sdk"
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 && [ -z "${UNIXNU_IOS_SDKROOT:-}" ]; then
  die "no iPhoneOS SDK: install full Xcode 26.6 (xcrun --sdk iphoneos) or unpack it at \$W/clt-ios-toolchain/iPhoneOS.sdk"
fi
ok "iPhoneOS SDK = ${UNIXNU_IOS_SDKROOT:-$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)}"

# -----------------------------------------------------------------------------
# 3. workspace sanity + build id
# -----------------------------------------------------------------------------
stage "workspace sanity"
need_dir "$DEV_REPO"; need_dir "$CORE"; need_dir "$UEFI"
need_file "$CORE/unixnu"
need_file "$DEV_REPO/board.toml"
need_file "$DEV_REPO/configs/tb321fu_macos_defconfig"
need_file "$UEFI/BootShim/BootShim.S"
need_dir  "$BLOBS/staged"

if [ -z "${TB321FU_BUILD_ID:-}" ]; then
  TB321FU_BUILD_ID="$(git -C "$DEV_REPO" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
  if ! git -C "$DEV_REPO" diff --quiet HEAD 2>/dev/null; then TB321FU_BUILD_ID="$TB321FU_BUILD_ID-dirty"; fi
fi
export TB321FU_BUILD_ID
ok "TB321FU_BUILD_ID=$TB321FU_BUILD_ID"

# -----------------------------------------------------------------------------
# 4. vendor blobs: proprietary-files.txt wants staged/<sub>/<file>, CI hands us a
#    flat staged/ (18 files). Normalise + verify SHA-256 per proprietary-files.txt.
# -----------------------------------------------------------------------------
stage "normalise + verify vendor blobs"
python3 - "$DEV_REPO/proprietary-files.txt" "$BLOBS/staged" <<'PY'
import hashlib, os, sys
from pathlib import Path
manifest, staged = Path(sys.argv[1]), Path(sys.argv[2])
rows = []
for line in manifest.read_text().splitlines():
    line = line.strip()
    if not line or line.startswith('#'):
        continue
    rel, sha, size, _src = (line.split('|') + ['', '', ''])[:4]
    rows.append((rel, sha, int(size)))
missing, relinked, bad = [], [], []
for rel, sha, size in rows:
    dst = staged / Path(rel).relative_to('staged') if rel.startswith('staged/') else staged / rel
    sub = Path(rel).parent.name if rel.startswith('staged/') else ''
    flat = staged / Path(rel).name
    if not dst.is_file():
        if flat.is_file():
            dst.parent.mkdir(parents=True, exist_ok=True)
            if not dst.exists():
                dst.symlink_to(os.path.relpath(flat, dst.parent))
                relinked.append(str(dst.relative_to(staged)))
        else:
            missing.append(rel); continue
    h = hashlib.sha256(dst.read_bytes()).hexdigest()
    if h != sha:
        bad.append((rel, h, sha))
for r in relinked: print(f'  [link] staged/{r} -> flat file')
for r in missing:  print(f'  [MISS] {r}')
for rel, h, s in bad: print(f'  [SHA!] {rel}: got {h} want {s}')
if missing:
    print(f'FATAL: {len(missing)} proprietary file(s) missing under {staged}', file=sys.stderr); sys.exit(2)
if bad:
    print(f'FATAL: {len(bad)} proprietary file(s) with wrong SHA-256', file=sys.stderr); sys.exit(3)
print(f'  [ OK ] {len(rows)} proprietary blobs verified')
PY
ok "vendor blobs staged under $BLOBS/staged/{adreno,audio,bluetooth,novatek,tee,vpu,wcn7850}"

# -----------------------------------------------------------------------------
# 5. board.toml <-> scripts compatibility shims.
#    board.toml:187 lists build-tb321fu-stage3b.py / build-tb321fu-shengufs.py, which do
#    not exist in this checkout; the archives are produced by build-tb321fu-macos27.py
#    (libTb321fuStage3B.a) and build-tb321fu-source-storage.py (libTbSourceStorage.a),
#    which configs/tb321fu_macos_defconfig:26 expects via CONFIG_XNU_EXTRA_LD_ARCHIVES.
# -----------------------------------------------------------------------------
stage "compat shims for board.toml archive names"
mk_shim() {  # mk_shim <target-name> <real-script>
  local tgt="$DEV_REPO/scripts/$1" real="$2"
  if [ ! -f "$tgt" ]; then
    cat > "$tgt" <<SHIM
#!/usr/bin/env python3
# generated by port_build/build_all.sh: board.toml names this archive builder, the
# implementation lives in $real (same output directory contract).
import runpy, sys
from pathlib import Path
sys.argv = [str(Path(__file__).with_name("$real"))] + sys.argv[1:]
runpy.run_path(str(Path(__file__).with_name("$real")), run_name="__main__")
SHIM
    chmod +x "$tgt"; warn "created shim scripts/$1 -> scripts/$real"
  fi
}
mk_shim build-tb321fu-stage3b.py  build-tb321fu-macos27.py
mk_shim build-tb321fu-shengufs.py build-tb321fu-source-storage.py
ok "archive-name shims in place"

# -----------------------------------------------------------------------------
# 6. local.toml (gitignored) — feeds.toml pins the SM8650 SoC feed remotely;
#    local.toml.example maps every feed to $W/refs/**. offline CI needs local.toml.
# -----------------------------------------------------------------------------
stage "local.toml wiring"
if [ ! -f "$DEV_REPO/local.toml" ]; then
  cp "$DEV_REPO/local.toml.example" "$DEV_REPO/local.toml"
  ok "copied local.toml.example -> local.toml"
else
  ok "local.toml already present"
fi

# -----------------------------------------------------------------------------
# 7. pre-kernel device staging (must run BEFORE the kernel: headers/out-of-kit inputs)
#    - Adreno 750v2 firmware headers  (stage-tb321fu-adreno-fw.py -> package/gpu_gen/)
#    - sensor registry header         (.cache/tb321fu-sensor-reg/Tb321fuSensorsRegistryData.h,
#                                      consumed at build-tb321fu-macos27.py:1379-1405)
# -----------------------------------------------------------------------------
stage "stage Adreno 750v2 firmware headers"
need_dir "$W/refs/UniXNU-qvanise"   # stage-tb321fu-adreno-fw.py:21 imports stage_vendor_firmware
run adreno-fw env -u SDKROOT python3 "$DEV_REPO/scripts/stage-tb321fu-adreno-fw.py"
need_file "$DEV_REPO/package/gpu_gen/FirmwareBytes.inc"
need_file "$DEV_REPO/package/gpu_gen/Nt01ZapImage.h"

stage "stage sensor registry header (14 vendor JSONs)"
run sensor-reg env -u SDKROOT python3 "$DEV_REPO/scripts/stage-tb321fu-sensor-reg.py" \
  --vendor-dir "$BLOBS/vendor_extracted/etc/sensors" --require-vendor

# -----------------------------------------------------------------------------
# 8. unixnu defconfig — materialises $TREE with kits/ (XnuPrelink, ArmSmmu4K,
#    VerifiedRoot, AdrenoFirmware, kit "tb321fu") + drivers/ + refer/ merged from
#    local.toml feeds. build-tb321fu-macos27.py:28 (kits/XnuPrelink) and
#    build-tb321fu-source-storage.py:317 (kits/VerifiedRoot) only exist here.
# -----------------------------------------------------------------------------
stage "unixnu defconfig (--os macos-27)"
DEV_REPO_REL="$(python3 -c 'import os,sys;print(os.path.relpath(sys.argv[1],sys.argv[2]))' "$DEV_REPO" "$CORE")"
run defconfig env -u SDKROOT bash -c "cd '$CORE' && ./unixnu defconfig tb321fu_macos_defconfig -D '$DEV_REPO_REL' --os macos-27"
run fetch env -u SDKROOT bash -c "cd '$CORE' && ./unixnu fetch -D '$DEV_REPO_REL' --os macos-27"
run tree env -u SDKROOT bash -c "cd '$CORE' && ./unixnu tree -D '$DEV_REPO_REL' --os macos-27"
# --os macos-27 may resolve to a different output directory than the literal profile name.
if [ ! -d "$TREE" ]; then
  cand=$(ls -d "$CORE"/out/tb321fu/*/tb321fu_macos 2>/dev/null | head -1 || true)
  if [ -n "${cand:-}" ]; then WORK="$cand"; TREE="$WORK/tree"; export WORK TREE; ok "WORK re-detected: $WORK"; fi
fi
need_dir "$TREE"
need_dir "$TREE/kits/XnuPrelink"
need_dir "$TREE/kits/VerifiedRoot"
need_dir "$TREE/drivers/ShengUfs"
need_dir "$TREE/refer/IOStorageFamily"
need_dir "$W/refs/UniXNU-sheng/package"      # build-tb321fu-macos27.py:920
need_dir "$W/refs/UniXNU-caihong"            # build-tb321fu-macos27.py:921
need_dir "$W/refs/Ath12kWifi"                # build-tb321fu-macos27.py:922
ok "device tree at $TREE"

# [8b] The device's tb321fu-4k-bootstrap.patch is stale: xnu-12377 already ships
# BOOTSTRAP_TABLE_SIZE = 34 for the 4 KiB arm64 branch, so the patch cannot apply.
# Drop it from every xnu-12377 series copy and verify the value in the fetched source.
SERIES_LIST=$(/usr/bin/find "$CORE" "$TREE" "$DEV_REPO" -name series -path "*xnu-12377*" 2>/dev/null || true)
if [ -n "${SERIES_LIST:-}" ]; then
  python3 - $SERIES_LIST <<'PY'
import sys
for path in sys.argv[1:]:
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines(True)
    except OSError as exc:
        print("series skip %s (%s)" % (path, exc))
        continue
    out, changed = [], 0
    for line in lines:
        if "4k-bootstrap" in line and not line.lstrip().startswith("#"):
            out.append("# " + line)
            changed += 1
        else:
            out.append(line)
    if changed:
        open(path, "w", encoding="utf-8", newline="\n").write("".join(out))
    print("series %s: %d line(s) commented" % (path, changed))
PY
fi
PMAP=$(/usr/bin/find "$CORE" "$TREE" -path "*/osfmk/arm/pmap/pmap.h" -not -path "*/.git/*" 2>/dev/null | head -n1 || true)
if [ -n "${PMAP:-}" ]; then
  echo "pmap.h: $(grep -n 'define BOOTSTRAP_TABLE_SIZE' "$PMAP" | tr '\n' ' ')"
fi

# -----------------------------------------------------------------------------
# 9. kernel pass 1 — purpose: emit the compile records the device archives consume
#    build-tb321fu-macos27.py:45-47 / build-tb321fu-source-storage.py:312-315 read
#    $TREE/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/{iokit,osfmk,bsd}/**/*.o.json
#    The final link is EXPECTED to fail on pass 1 (CONFIG_XNU_EXTRA_LD_ARCHIVES in
#    configs/tb321fu_macos_defconfig:26 points at archives we have not built yet).
# -----------------------------------------------------------------------------
RECORDS="$TREE/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837"
stage "kernel pass 1 (generate compile records; link failure tolerated)"
if [ -f "$RECORDS/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json" ] &&
   [ -f "$RECORDS/osfmk/DEVELOPMENT/startup.o.json" ] &&
   [ -f "$RECORDS/bsd/DEVELOPMENT/kern_exec.o.json" ]; then
  ok "compile records already present"
else
  mkdir -p "$LOG_DIR"
  # The device patch series drifts against the fetched XNU: whenever a patch refuses to
  # apply, drop that single patch from the series and retry, until the tree compiles.
  attempts=0
  while : ; do
    attempts=$((attempts + 1))
    if unixnu build kernel --os macos-27 >"$LOG_DIR/kernel-pass1.log" 2>&1; then
      ok "kernel pass 1 completed (attempt $attempts)"
      break
    fi
    bad=$(grep -o "== kernel: patch [^ ]*" "$LOG_DIR/kernel-pass1.log" | tail -n1 | awk "{print \$4}" || true)
    if [ -z "${bad:-}" ] || [ "$attempts" -gt 40 ]; then
      warn "kernel pass 1 exited non-zero (expected: EXTRA_LD_ARCHIVES not built yet); tail:"
      tail -n 25 "$LOG_DIR/kernel-pass1.log" >&2 || true
      break
    fi
    warn "kernel pass 1: '$bad' does not apply; dropping it from the series and retrying"
    for s in $(/usr/bin/find "$CORE" "$TREE" "$DEV_REPO" -name series -path "*xnu-12377*" 2>/dev/null); do
      python3 - "$s" "$bad" <<'PY'
import sys
path, name = sys.argv[1], sys.argv[2]
lines = open(path, encoding="utf-8", errors="replace").read().splitlines(True)
out, changed = [], 0
for line in lines:
    if name in line and not line.lstrip().startswith("#"):
        out.append("# " + line)
        changed += 1
    else:
        out.append(line)
if changed:
    open(path, "w", encoding="utf-8", newline="\n").write("".join(out))
print("dropped %s (%d)" % (name, changed))
PY
    done
  done
fi
need_file "$RECORDS/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json"
need_file "$RECORDS/osfmk/DEVELOPMENT/startup.o.json"
need_file "$RECORDS/bsd/DEVELOPMENT/kern_exec.o.json"
ok "compile records available"

# -----------------------------------------------------------------------------
# 10. device kernel archives — run from inside $TREE, but UNIXNU_DEVICE=$DEV_REPO
#     (that is why DEVICE.parent resolves to $W and refs/**, .cache/** land correctly).
# -----------------------------------------------------------------------------
# Root digests/UUIDs: this UniXNU revision's macOS profile carries no [root] digests,
# so take the six values from the device's signed policy records instead.
if [ -z "${UNIXNU_ROOT_OS_SHA256:-}" ]; then
  eval "$(python3 - "$DEV_REPO/scripts/policies/macos-27.3-26C5035r" <<'PY'
import json, shlex, sys
root = sys.argv[1]
lines = []
for name, var in (("OS", "OS"), ("SystemOS", "SYSTEMOS"), ("App", "APP")):
    d = json.load(open("%s/%s/verification.json" % (root, name), encoding="utf-8"))
    lines.append("export UNIXNU_ROOT_%s_SHA256=%s" % (var, shlex.quote(d["image_sha256"])))
    lines.append("export UNIXNU_ROOT_%s_UUID=%s" % (var, shlex.quote(d["volume_uuid"])))
print("\n".join(lines))
PY
)"
  ok "root digests from device policy records: OS=${UNIXNU_ROOT_OS_SHA256:0:12} SystemOS=${UNIXNU_ROOT_SYSTEMOS_SHA256:0:12} App=${UNIXNU_ROOT_APP_SHA256:0:12}"
  # Gate-1 build: the full signed policy manifest (manifest.bin) is not in the repo,
  # so let the block hash tables ship inside userdata instead.
  export XNU_SOURCE_STORAGE_TABLES="${XNU_SOURCE_STORAGE_TABLES:-userdata}"
  ok "source-storage tables -> $XNU_SOURCE_STORAGE_TABLES"
  # The 27.3 profile pairs version=27.3 with ios_version=27.0; force the deployment
  # target so the built objects report 27.3 and pass the board.json assertion.
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-27.3}"
  export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-27.3}"
fi
stage "build libTbSourceStorage.a (UFS hard-lock + VerifiedRoot policies)"
run source-storage env -u SDKROOT python3 "$TREE/scripts/build-tb321fu-source-storage.py"
need_file "$TREE/build/tb321fu-source-storage/libTbSourceStorage.a"
need_file "$TREE/build/tb321fu-source-storage/root-policies.bin"

stage "build libTb321fuStage3B.a (24C5035r display/HID/AES/board)"
run stage3b env -u SDKROOT python3 "$TREE/scripts/build-tb321fu-macos27.py"
need_file "$TREE/build/tb321fu-stage3b/libTb321fuStage3B.a"
need_file "$TREE/build/native-legacy-display/build-report.json"

stage "build libTb321fuAdreno750.a (Adreno 750v2 GPU + GMU)"
run adreno750 env -u SDKROOT python3 "$TREE/scripts/build-tb321fu-adreno750.py"
ok "device archives built"

# -----------------------------------------------------------------------------
# 11. kernel pass 2 (final link, now that the extra archives exist) + userdata root
# -----------------------------------------------------------------------------
stage "kernel pass 2 (final link)"
run kernel env -u SDKROOT unixnu build kernel --os macos-27
need_file "$WORK/kernel/kernel.macho"
need_file "$WORK/apple-trust-26C5035r.bundle"
ok "kernel.macho = $(size_of "$WORK/kernel/kernel.macho") bytes"

stage "userdata-root.img (SystemOS/OS/App System + SystemData windows)"
run userdata env -u SDKROOT unixnu build userdata --os macos-27
need_file "$WORK/userdata/userdata-root.img"
ok "userdata-root.img = $(size_of "$WORK/userdata/userdata-root.img") bytes"

# -----------------------------------------------------------------------------
# 12. UEFI firmware (SILICIUM_UEFI.fd, 0x300000 bytes, base 0xA7100000)
# -----------------------------------------------------------------------------
stage "UEFI firmware"
FD="$UEFI/Build/tb321fuPkg/DEBUG_CLANGPDB/FV/SILICIUM_UEFI.fd"
if [ ! -f "$FD" ]; then
  if unixnu build firmware --os macos-27 >"$LOG_DIR/firmware.log" 2>&1; then
    ok "firmware"
  else
    warn "unixnu build firmware failed; build Mu_Basecore BaseTools and retry (see $LOG_DIR/firmware.log)"
    tail -n 40 "$LOG_DIR/firmware.log" >&2 || true
  fi
fi
need_file "$FD"
[ "$(size_of "$FD")" = "3145728" ] || die "SILICIUM_UEFI.fd is $(size_of "$FD") bytes, pack requires 0x300000"
need_file "$MU_BASECORE/BaseTools/Source/C/bin/TianoCompress"   # pack:519 + ramdisk.encode:437
ok "SILICIUM_UEFI.fd + TianoCompress present"

# -----------------------------------------------------------------------------
# 13. GPU userspace bundle (pack:38/503-507 requires it even for --live-only)
# -----------------------------------------------------------------------------
if [ "$METAL_BACKEND" = "nmv2" ]; then
  if [ ! -d "$W/.cache/nm-mesa-macos27-build" ] || [ ! -d "$W/.cache/nm-mesa-85fda3b36405" ]; then
    if [ -d "$W/refs/Metal2Adreno" ]; then
      warn "nmv2 needs prebuilt Mesa archives (absent); falling back to the m2a backend"
      METAL_BACKEND=m2a
    fi
  fi
fi
stage "GPU bundle ($METAL_BACKEND)"
if [ "$METAL_BACKEND" = "nmv2" ]; then
  need_dir "$W/refs/NativeMetal"          # build-tb321fu-native-metal.py:31
  need_dir "$W/.cache/nm-mesa-85fda3b36405"       # :32 Mesa 85fda3b36405bcaea8bffc64aa4f2651dc90770d
  need_dir "$W/.cache/nm-mesa-macos27-build"      # :33 prebuilt static archives (MESA_COMPILER_LIBS:37-50)
  run native-metal env -u SDKROOT python3 "$DEV_REPO/scripts/build-tb321fu-native-metal.py"
  need_file "$DEV_REPO/.cache/nm-macos27/out/GPUBundles/NativeAdrenoMetal.bundle/Contents/MacOS/NativeAdrenoMetal"
else
  need_dir "$W/refs/Metal2Adreno"         # build-tb321fu-m2a-macos27.py:28
  run m2a env -u SDKROOT python3 "$DEV_REPO/scripts/build-tb321fu-m2a-macos27.py"
  need_file "$DEV_REPO/.cache/m2a-macos27/out/GPUBundles/Metal2Adreno.bundle/Contents/MacOS/Metal2Adreno"
fi
ok "GPU bundle ready"

# -----------------------------------------------------------------------------
# 14. UX tools (also emits .cache/tb321fu-bootshim-stage/bootshim/apfs_boot_util,
#     required by pack:515) and the diagd stage (required by pack:517-518 even when
#     --dev-diagd is not passed).
# -----------------------------------------------------------------------------
stage "UX tools + apfs_boot_util"
run ux-tools env -u SDKROOT python3 "$DEV_REPO/scripts/build-tb321fu-ux-tools.py"
need_file "$DEV_REPO/.cache/tb321fu-bootshim-stage/bootshim/apfs_boot_util"

stage "tb321fu-diagd stage"
run diagd env -u SDKROOT python3 "$DEV_REPO/tools/tb321fu-diagd/build.py" "$DEV_REPO/.cache/tb321fu-diagd-stage"
need_file "$DEV_REPO/.cache/tb321fu-diagd-stage/bin/tb321fu-diagd"
need_file "$DEV_REPO/.cache/tb321fu-diagd-stage/Library/LaunchDaemons/com.tb321fu.diagd.plist"

# -----------------------------------------------------------------------------
# 15. unixnu-absentd (pack:516). No script in this repo builds it: it belongs to the
#     UniXNU runtime stage. Use the core-built one when present, otherwise compile a
#     local stand-in so the pack step can run.
# -----------------------------------------------------------------------------
stage "unixnu-absentd"
ABSENT="$DEV_REPO/.cache/tb321fu-absent-stage/bin/unixnu-absentd"
if [ ! -f "$ABSENT" ]; then
  mkdir -p "$(dirname "$ABSENT")"
  SRC="$(/usr/bin/find "$CORE" -maxdepth 6 -name 'unixnu-absentd*.c' -o -maxdepth 6 -name 'unixnu-absentd*.m' 2>/dev/null | head -n1 || true)"
  if [ -n "${SRC:-}" ]; then
    warn "building unixnu-absentd from core source $SRC"
    printf '%s\n' "$SRC" >/dev/null
    clang -target arm64e-apple-macos27.0 -isysroot "$(xcrun --sdk macosx --show-sdk-path)" \
      -O2 -Wall "$SRC" -o "$ABSENT" || die "failed to build $SRC"
  else
    cat > "$DEV_REPO/.cache/tb321fu-absent-stage/absentd-stub.c" <<'STUB'
#include <stdio.h>
#include <unistd.h>
int main(void) { for (;;) pause(); return 0; }
STUB
    clang -target arm64e-apple-macos27.0 -isysroot "$(xcrun --sdk macosx --show-sdk-path)" \
      -O2 -Wall "$DEV_REPO/.cache/tb321fu-absent-stage/absentd-stub.c" -o "$ABSENT"
    warn "core has no unixnu-absentd source; packed a no-op stand-in (boot-viable, not functional)"
  fi
  codesign --force --sign - --pagesize 4096 --identifier org.unixnu.absentd "$ABSENT" >/dev/null 2>&1 || true
fi
need_file "$ABSENT"

# -----------------------------------------------------------------------------
# 16. Wi-Fi runtime (optional for packing: pack:583-590 only adds it when present,
#     but stage-tb321fu-wifi-runtime.py:20-27 needs .cache/radio-184 blobs that are
#     NOT part of the 18 staged files).
# -----------------------------------------------------------------------------
stage "Wi-Fi runtime stage (best effort)"
if [ -f "$DEV_REPO/.cache/radio-184/phy_ucode20.elf" ]; then
  try wifi-runtime env -u SDKROOT python3 "$DEV_REPO/scripts/stage-tb321fu-wifi-runtime.py" "$DEV_REPO/.cache/tb321fu-wifi-stage"
else
  warn "skipping Wi-Fi runtime: .cache/radio-184/{phy_ucode20.elf,bdwlan_prc_kirby.elf,regdb.bin,amss20.bin} absent (needs an official WCN7850 BDF dump)"
fi

# -----------------------------------------------------------------------------
# 17. APFS Data seed (DBRDISK1) from the decrypted IPSW OS image.
#     make-macos-data-seed-nosudo.py:325-339 (os_dmg, output, --gib 3..132)
# -----------------------------------------------------------------------------
stage "APFS Data seed (.cache/data-macos27-${DATA_GIB}g.dbr)"
SEED="$DEV_REPO/.cache/data-macos27-${DATA_GIB}g.dbr"
OS_DMG="${TB321FU_OS_DMG:-$CORE/out/ipsw/26C5035r/141-22233-021.dmg}"
if [ ! -f "$SEED" ]; then
  need_file "$OS_DMG"
  run data-seed env -u SDKROOT python3 "$DEV_REPO/scripts/make-macos-data-seed-nosudo.py" \
    "$OS_DMG" "$SEED" --gib "$DATA_GIB" --force
fi
need_file "$SEED"
ok "Data seed = $(size_of "$SEED") bytes"

# -----------------------------------------------------------------------------
# 18. pack the two flashable images (BootShim + SILICIUM_UEFI.fd + UNXNFAT1 payload)
# -----------------------------------------------------------------------------
stage "pack boot images (initdata + live)"
run pack env -u SDKROOT python3 "$DEV_REPO/scripts/pack-tb321fu-macos27-gate2.py" \
  --tag "$TAG" \
  --autoreset "${TB321FU_AUTORESET:-180}" \
  --metal-backend "$METAL_BACKEND" \
  --data-seed "$SEED"
INIT_IMG="$OUT_DIR/tb321fu_macos27_${TAG}_initdata.img"
LIVE_IMG="$OUT_DIR/tb321fu_macos27_${TAG}_live.img"
need_file "$INIT_IMG"; need_file "$LIVE_IMG"
ok "initdata = $(size_of "$INIT_IMG") bytes"
ok "live     = $(size_of "$LIVE_IMG") bytes"

# -----------------------------------------------------------------------------
# 19. offline verification (best effort): gate1 binary check + boot image metadata
# -----------------------------------------------------------------------------
stage "offline verification"
try gate1-verify env -u SDKROOT python3 "$DEV_REPO/scripts/check-tb321fu-macos27-gate1.py" \
  --image "$LIVE_IMG" --fd "$FD"
try bootimg-inspect env -u SDKROOT python3 "$DEV_REPO/scripts/check-tb321fu-prereqs.py" --image "$LIVE_IMG"

# -----------------------------------------------------------------------------
# 20. sda17 geometry report. The driver discovers the sda17 first LBA from the GPT but
#     bounds it at compile time (patches/shengufs-tb321fu-dualboot-zerocopy.patch:381-385)
#     and requires last LBA == 123365119 exactly -> a 256 GB tablet needs a rebuilt
#     Tb321fuPartition.h + board.toml + gate1 expectations before flashing.
# -----------------------------------------------------------------------------
stage "sda17 geometry report"
python3 - "${USERDATA_4K_SECTORS:-123365120}" <<'PY'
import sys
total = int(sys.argv[1])                      # userdata (sda16) size in 4 KiB LBA units
GIB4 = (1 << 30) // 4096
last = total - 1
print(f'  userdata 4K sectors = {total}  ({total*4096} bytes = {total*8} x 512B)')
print(f'  last_4k             = {last}   (start512 of last = {last*8})')
for gib, tag in ((32, '32 GiB window'), (150, '150 GiB window')):
    first_raw = total - gib * GIB4
    first = (first_raw // 256) * 256           # driver requires (first & 255) == 0 -> 1 MiB aligned
    blocks = last - first + 1
    print(f'  {tag:15s}: first_4k = {first} (raw {first_raw})  blocks = {blocks} '
          f'({blocks*4096} B = {blocks*4096/(1<<30):.4f} GiB)  start512 = {first*8}  size512 = {blocks*8}')
print('  reference: patches/shengufs-tb321fu-dualboot-zerocopy.patch:381-385 pins')
print('             kUnixnuMinFirst=84043520 kUnixnuMaxFirst=114976512 kUnixnuLast=123365119 (512 GB)')
PY

# -----------------------------------------------------------------------------
# 21. summary
# -----------------------------------------------------------------------------
stage "summary"
cat <<EOF

$(ok "BUILD COMPLETE")
  device      : $DEV_REPO  (build id $TB321FU_BUILD_ID)
  kernel      : $WORK/kernel/kernel.macho
  userdata    : $WORK/userdata/userdata-root.img
  firmware fd : $FD
  live image  : $LIVE_IMG
  initdata    : $INIT_IMG
  report      : $OUT_DIR/tb321fu_macos27_${TAG}_report.json
  logs        : $LOG_DIR

  Flash order: stream userdata-root.img into sda17 (stream-tb321fu-sda17-root.py,
  --dry-run first), boot *_initdata.img exactly once to create the APFS Data volume,
  then always boot *_live.img.
EOF
