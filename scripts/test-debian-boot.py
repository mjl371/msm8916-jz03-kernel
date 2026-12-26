#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Exercise real packer entry point with a synthetic ARM64 image and FDT."""
import gzip
import pathlib
import struct
import subprocess
import sys
import tempfile

packer = pathlib.Path(__file__).with_name("make-debian-boot.py")
uuid = "cb877d17-d699-4d60-a943-cea75b42bbae"
with tempfile.TemporaryDirectory() as tmp:
    base = pathlib.Path(tmp)
    kernel, initrd = base / "kernel", base / "initrd"
    raw = bytearray(4096)
    raw[56:60] = b"ARM\x64"
    dtb = struct.pack(">II", 0xd00dfeed, 40) + bytes(32)
    kernel.write_bytes(gzip.compress(raw) + dtb)
    initrd.write_bytes(gzip.compress(bytes(range(256)) * 10, compresslevel=0))
    for mode in ("initrd", "direct", "partuuid", "probe"):
        direct = mode in ("direct", "partuuid")
        out = base / (mode + ".img")
        args = [sys.executable, str(packer), str(kernel), str(initrd), uuid, str(out)]
        if mode == "direct":
            args += ["--direct-root", "rootfs"]
        elif mode == "partuuid":
            args += ["--direct-partuuid", uuid]
        elif mode == "probe":
            args += ["--probe"]
        subprocess.run(args, check=True)
        buf = out.read_bytes()
        assert buf[:8] == b"ANDROID!"
        ksz, ka, rsz, ra, _, _, ta, page, _, _ = struct.unpack_from("<10I", buf, 8)
        assert (ka, ra, ta, page) == (0x80080000, 0x82000000, 0x81e00000, 2048)
        assert buf[page:page + ksz] == kernel.read_bytes()
        cmd = buf[64:576].split(b"\0", 1)[0]
        if direct:
            assert rsz == 0
            if mode == "direct":
                assert b"root=PARTLABEL=rootfs" in cmd
            else:
                assert ("root=PARTUUID=" + uuid).encode() in cmd
            assert len(buf) == page + (ksz + page - 1) // page * page
        else:
            assert rsz == initrd.stat().st_size
            if mode == "probe":
                assert b"rdinit=/init" in cmd and b"root=" not in cmd
            else:
                assert ("root=UUID=" + uuid).encode() in cmd
            offset = page + (ksz + page - 1) // page * page
            assert buf[offset:offset + rsz] == initrd.read_bytes()
print("Boot v0 direct-root, PARTUUID, initramfs and probe tests passed.")
