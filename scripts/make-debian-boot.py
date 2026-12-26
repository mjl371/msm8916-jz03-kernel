#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Make a NEW unsigned JZ03 Android v0 boot image; no hardware or private template."""
import argparse
import hashlib
import pathlib
import re
import struct
import uuid
import zlib

p = argparse.ArgumentParser(description=__doc__)
p.add_argument("image_gz_dtb", type=pathlib.Path)
p.add_argument("initrd", type=pathlib.Path)
p.add_argument("rootfs_uuid", type=uuid.UUID)
p.add_argument("output", type=pathlib.Path)
direct = p.add_mutually_exclusive_group()
direct.add_argument("--direct-root", metavar="PARTLABEL", help="Skip initramfs; root via GPT partition label")
direct.add_argument("--direct-partuuid", type=uuid.UUID, help="Skip initramfs; use local GPT UUID (do not upload device-specific identifiers)")
direct.add_argument("--probe", action="store_true", help="Run a standalone read-only diagnostic initramfs")
p.add_argument("--boot-mib", type=int, default=64)
a = p.parse_args()
if a.direct_root and not re.fullmatch(r"[A-Za-z0-9_.-]{1,36}", a.direct_root):
    p.error("Invalid GPT partition label")
if not 8 <= a.boot_mib <= 128:
    p.error("boot partition must be 8..128 MiB")
kernel = a.image_gz_dtb.read_bytes()
direct_boot = bool(a.direct_root or a.direct_partuuid)
ramdisk = b"" if direct_boot else a.initrd.read_bytes()
decompress = zlib.decompressobj(31)
image = decompress.decompress(kernel)
fdt = decompress.unused_data
assert decompress.eof and image[56:60] == b"ARM\x64"
assert len(fdt) >= 40 and fdt[:4] == b"\xd0\x0d\xfe\xed"
assert struct.unpack_from(">I", fdt, 4)[0] == len(fdt)
if not direct_boot:
    assert ramdisk[:2] == b"\x1f\x8b" and len(ramdisk) > 1024

# Geometry verified from the current JZ03 Debian boot: no private IDs.
PAGE = 2048
KADDR, RADDR, TADDR = 0x80080000, 0x82000000, 0x81E00000
assert KADDR + len(image) <= TADDR < RADDR
assert RADDR + len(ramdisk) <= 0x86000000
root = (f"PARTLABEL={a.direct_root}" if a.direct_root else
        f"PARTUUID={a.direct_partuuid}" if a.direct_partuuid else f"UUID={a.rootfs_uuid}")
root_args = "rdinit=/init" if a.probe else f"root={root} rootfstype=ext4 rootwait rw"
cmdline = f"earlycon {root_args} console=ttyMSM0,115200 no_framebuffer=true loglevel=7".encode()
assert len(cmdline) < 512
h = bytearray(PAGE)
h[:8] = b"ANDROID!"
struct.pack_into("<10I", h, 8, len(kernel), KADDR, len(ramdisk), RADDR,
                 0, 0, TADDR, PAGE, 0, 0)
h[48:64] = b"jz03-debian13".ljust(16, b"\0")
h[64:576] = cmdline.ljust(512, b"\0")
sha = hashlib.sha1()
for data in (kernel, ramdisk, b""):
    sha.update(data)
    sha.update(struct.pack("<I", len(data)))
h[576:608] = sha.digest().ljust(32, b"\0")
def pad(data):
    return data.ljust((len(data) + PAGE - 1) // PAGE * PAGE, b"\0")
blob = bytes(h) + pad(kernel) + pad(ramdisk)
assert len(blob) <= a.boot_mib * 1024 * 1024
# Verify header and payload boundaries before writing.
assert struct.unpack_from("<I", blob, 8)[0] == len(kernel)
assert blob[PAGE:PAGE + len(kernel)] == kernel
start = PAGE + len(pad(kernel))
assert blob[start:start + len(ramdisk)] == ramdisk
with a.output.open("xb") as out:
    out.write(blob)
print(f"Unsigned Android boot v0 image: {len(blob)} bytes, kernel={len(image)}, ramdisk={len(ramdisk)}")
