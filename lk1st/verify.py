#!/usr/bin/env python3
"""Check the final ELF, the bundled LK1ST DTB and the JZ03 partition limits."""
import struct
import subprocess
import sys
from pathlib import Path


def require(ok, msg):
    if not ok:
        raise SystemExit(msg)


def prop(node, key, fmt="x"):
    return subprocess.check_output(
        ["fdtget", "-t", fmt, str(dt), node, key], text=True).strip()


image, dt = map(Path, sys.argv[1:])
data = image.read_bytes()
require(len(data) <= 1024 * 1024, "aboot partition overflow")
require(data[:6] == b"\x7fELF\x01\x01", "expected little-endian ELF32")
require(struct.unpack_from("<HH", data, 16) == (2, 40), "expected ARM executable")
entry, phoff = struct.unpack_from("<II", data, 24)
stride, count = struct.unpack_from("<HH", data, 42)
require(entry == 0x8f600000 and stride == 32, "unexpected entry or program header")
loaded = []
hash_segment = False
for i in range(count):
    typ, off, va, pa, size, mem, flags, align = struct.unpack_from("<8I", data, phoff + i*stride)
    require(off+size <= len(data), "truncated segment")
    if typ == 1:
        require(entry <= pa and pa+mem <= entry+0x100000 and size <= mem, "LK memory bounds")
        loaded.append(data[off:off+size])
    elif (flags & 0x07000000) == 0x02000000:
        hash_segment = struct.unpack_from("<II", data, off) == (0, 3)
require(hash_segment, "expected Qualcomm MBN v3 header")
require(any(dt.read_bytes() in seg for seg in loaded), "DTB missing from load segment")
require(prop("/", "qcom,msm-id") == "ce 0", "wrong SoC")
require(prop("/", "qcom,board-id") == "8 100", "wrong board")
board = "/lk2nd/jz03"
require(prop(board, "compatible", "s") == "xiaoxun,jz03", "wrong board name")
keys = board + "/gpio-keys"
require(prop(keys, "compatible", "s") == "gpio-keys", "missing key driver")
require(subprocess.check_output(["fdtget","-l",str(dt),keys], text=True).split() == ["reset"], "extra keys")
require(prop(keys+"/reset", "lk2nd,code") == "122", "expected KEY_HOME")
require(prop(keys+"/reset", "gpios") == "47494f01 8 11", "expected TLMM GPIO8 active-low pull-up")
print(f"PASS: ARM32 entry={entry:#x}, {len(data)} bytes, MBN v3, JZ03 GPIO8 -> KEY_HOME")
