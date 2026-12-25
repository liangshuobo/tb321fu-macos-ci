#!/usr/bin/env python3
"""CI patches for Nothing1024/y700-gen3-macos on a 12+256 TB321FU (ZUXOS 1.1.10.138 / Android 15).

Applied to the freshly cloned device repo before build_all.sh runs.
Everything here is a *number*: vendor blob hashes taken from this tablet,
and the sda17 geometry recomputed for a 256 GB LUN0 (458,175,128 x 512B sectors).
"""
import os
import re
import sys

W = sys.argv[1] if len(sys.argv) > 1 else os.getcwd()
DEV = os.path.join(W, "y700-gen3-macos")

# ---------------------------------------------------------------- vendor blobs
# name -> (sha256, bytes) measured on this tablet
ACTUAL = {
    "staged/adreno/a750_sqe.fw": ("a739a1ef14e4418c5a1f1e1da444deb71aeeb4a31370ab41a4dddf378ab5683d", 85044),
    "staged/adreno/a750_zap.mbn": ("81aa0c0306c724177f209de1cb26bfb755b47973a1a43703d583618bb1267169", 12088),
    "staged/novatek/novatek_ts_boe_fw.bin": ("3be605c63988ab49e5896107f28097e4ef2132527097a71a6b034ae72cd38d9c", 196608),
    "staged/novatek/novatek_ts_csot_fw.bin": ("d668c0cdc69dccb007db8eab4a70ff003fb0e400284760731edd5b737203f5d5", 196608),
    "staged/vpu/vpu33_4v.mbn": ("06b5309d138ebde87917a7c4b590a537ff1b5660ba521e874995443026b1d6d0", 2339528),
    "staged/wcn7850/Data20.msc": ("27a99ffef54d3af5958441c54ff27a2db29d38c6403b9f4505c4e8fa2eb54967", 1274052),
    "staged/wcn7850/amss20.bin": ("b96b0b22a03d5f4157184b9ec3b7c2ebdf6e8027f95ebce550bc7758f0cb31e0", 6422592),
}
ACTUAL.update({
    "staged/wcn7850/bdwlan_prc_kirby.elf": ("51cf071cb73ed722bf9efea81d21e0270846eb65d6d57cd129ccbfab8cabeb27", 88860),
    "staged/wcn7850/phy_ucode20.elf": ("7f269130c3d0a209e5c51f54c3bf40062e582d72242bc99dc73d45f1475ca270", 299660),
    "staged/wcn7850/regdb.bin": ("84b55a5691d02b78b96face90b2ba69718a2e617434ffb888a4943b9d2ada5a5", 24278),
})
DROP = ("staged/bluetooth/hmtbtfw20.tlv", "staged/bluetooth/hmtbtfw20.ver",
        "staged/bluetooth/hmtnv20.b0202", "staged/bluetooth/hmtnv20.b104",
        "staged/bluetooth/hmtnv20_Kirby_prc.bin",
        "staged/lpass/adsp.mbn", "staged/lpass/adsp_dtb.mbn")

# ------------------------------------------------------------- 256 GB geometry
OLD_LAST, NEW_LAST = 123365119, 57271890
OLD_FIRST32, NEW_FIRST32 = 114976512, 48883200
OLD_FIRST150, NEW_FIRST150 = 84043520, 17950208


def patch(path, pairs, required=False):
    if not os.path.exists(path):
        print(f"  skip (absent): {path}")
        return
    text = open(path, encoding="utf-8", errors="replace").read()
    before = text
    for a, b in pairs:
        text = text.replace(a, b)
    if text != before:
        open(path, "w", encoding="utf-8", newline="\n").write(text)
        print(f"  patched: {path}")
    else:
        print(f"  unchanged: {path}")


print("== proprietary-files.txt")
pf = os.path.join(DEV, "proprietary-files.txt")
lines = open(pf, encoding="utf-8").read().splitlines()
out = []
for line in lines:
    if line.startswith("#") or not line.strip():
        out.append(line)
        continue
    rel = line.split("|", 1)[0]
    if rel in DROP:
        print(f"  dropped (absent on this tablet): {rel}")
        continue
    if rel in ACTUAL:
        sha, size = ACTUAL[rel]
        old = line
        parts = line.split("|")
        parts[1] = sha
        parts[2] = str(size)
        line = "|".join(parts)
        print(f"  hash {rel}: {old.split('|')[1][:12]} -> {sha[:12]} ({size} B)")
    out.append(line)
open(pf, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")

print("== board.toml (sda17 geometry + data seed)")
patch(os.path.join(DEV, "board.toml"), [
    (f"first_lba = {OLD_FIRST150}\nlast_lba = {OLD_LAST}",
     f"first_lba = {NEW_FIRST32}\nlast_lba = {NEW_LAST}"),
    (f"first_lba = {OLD_FIRST32}", f"first_lba = {NEW_FIRST32}"),
    (f"last_lba = {OLD_LAST}", f"last_lba = {NEW_LAST}"),
    ("data_gib = 130", "data_gib = 13"),
])

print("== ShengUfs dual-boot patch constants")
patch(os.path.join(DEV, "patches", "shengufs-tb321fu-dualboot-zerocopy.patch"), [
    (f"kUnixnuLast = {OLD_LAST}", f"kUnixnuLast = {NEW_LAST}"),
    (f"kUnixnuLast = {OLD_LAST}u", f"kUnixnuLast = {NEW_LAST}u"),
    (str(OLD_LAST), str(NEW_LAST)),
    (str(OLD_FIRST32), str(NEW_FIRST32)),
    (str(OLD_FIRST150), str(NEW_FIRST150)),
])

print("== check / stream scripts constants")
for name in ("check-tb321fu-macos27-gate1.py", "check-tb321fu-prereqs.py",
             "stream-tb321fu-sda17-root.py"):
    p = os.path.join(DEV, "scripts", name)
    pairs = [(str(OLD_LAST), str(NEW_LAST)), (str(OLD_FIRST32), str(NEW_FIRST32)),
             (str(OLD_FIRST150), str(NEW_FIRST150))]
    if name == "stream-tb321fu-sda17-root.py":
        pairs.append(("DEFAULT_32G_START_512 = 919812096", "DEFAULT_32G_START_512 = 391065600"))
        pairs.append(("919812096", "391065600"))
    patch(p, pairs)

print("== done")

