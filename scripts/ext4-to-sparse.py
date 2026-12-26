#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Pack checked offline ext4 into Android sparse RAW + DONT_CARE (never FILL).

dumpe2fs uses libext2fs's bitmap reader, including checksum validation and
uninitialized group handling. We fail closed unless complete free runs agree
with the per-group and superblock counters; group metadata must never be free.
Run e2fsck -fn before packing and after expanding to a regular test file.
"""
import argparse
import os
import re
import stat
import struct
import subprocess
from pathlib import Path

HEADER = struct.Struct("<I4H4I")
CHUNK = struct.Struct("<2H2I")
MAGIC, RAW, SKIP = 0xED26FF3A, 0xCAC1, 0xCAC3
BLOCK = 4096
RAW_LIMIT = (32 * 1024 * 1024) // BLOCK
IO = 1024 * 1024


def require(ok, message):
    if not ok:
        raise ValueError(message)


def regular(path):
    s = path.stat()
    require(stat.S_ISREG(s.st_mode), f"not a regular file: {path}")
    return s


def layout_from_dump(dump, size):
    # Parse block-level (not bigalloc cluster-level) bitmaps in C locale.
    def header(name):
        m = re.search(r"^" + re.escape(name) + r":\s*(.+)$", dump, re.M)
        require(m is not None, f"missing dumpe2fs field: {name}")
        return m[1].strip()

    require(int(header("Block size")) == BLOCK, "only 4096-byte ext4 blocks supported")
    require(int(header("First block")) == 0, "unexpected first ext4 block")
    require("bigalloc" not in header("Filesystem features").split(), "bigalloc unsupported")
    blocks = int(header("Block count"))
    free_count = int(header("Free blocks"))
    require(blocks > 0 and size == blocks * BLOCK and blocks <= 0xFFFFFFFF,
            "image length differs from ext4 block count")
    groups = list(re.finditer(r"^Group (\d+): \(Blocks (\d+)(?:-(\d+))?\)[^\n]*$", dump, re.M))
    require(groups, "missing ext4 groups")
    free = []
    metadata = []
    next_block = 0
    for i, group in enumerate(groups):
        gno, first, last = int(group[1]), int(group[2]), int(group[3] or group[2])
        require(gno == i and first == next_block and first <= last < blocks,
                "non-contiguous or invalid ext4 groups")
        next_block = last + 1
        body = dump[group.end():groups[i + 1].start() if i + 1 < len(groups) else len(dump)]
        count = re.findall(r"^\s*(\d+) free blocks?,", body, re.M)
        ranges = re.findall(r"^  Free blocks:[ \t]*(.*)$", body, re.M)
        require(len(count) == len(ranges) == 1, "missing or ambiguous free block map")
        group_free = 0
        previous = first - 1
        for token in ranges[0].split(",") if ranges[0].strip() else []:
            m = re.fullmatch(r"(\d+)(?:-(\d+))?", token.strip())
            require(m is not None, "invalid free block range")
            start, end = int(m[1]), int(m[2] or m[1])
            require(previous < start <= end <= last and start >= first,
                    "invalid/out-of-order group free blocks")
            free.append((start, end + 1))
            group_free += end - start + 1
            previous = end
        require(group_free == int(count[0]), "group bitmap/count discrepancy")
        for m in re.finditer(
            r"(?:[Pp]rimary superblock|[Bb]ackup superblock|Group descriptors?|"
            r"Reserved GDT blocks|Block bitmap|Inode bitmap|Inode table) at (\d+)(?:-(\d+))?", body
        ):
            start, end = int(m[1]), int(m[2] or m[1])
            require(0 <= start <= end < blocks, "metadata outside ext4 image")
            metadata.append((start, end + 1))
        for name in ("Block bitmap at", "Inode bitmap at", "Inode table at"):
            require(name in body, f"missing {name}")
    require(next_block == blocks, "incomplete ext4 group coverage")
    require(sum(e - s for s, e in free) == free_count, "superblock free count disagrees")
    # Check superblocks, group descriptors and all group metadata, even if
    # flex_bg has moved metadata into a different block group.
    require((0, 1) in metadata, "primary superblock missing")
    for start, end in metadata:
        require(not any(s < end and e > start for s, e in free),
                "ext4 metadata marked free")
    # Build exact partition coverage, splitting RAW writes by 32 MiB; the
    # host can further resparse for smaller Fastboot download buffers.
    spans = []
    pos = 0
    for start, end in free + [(blocks, blocks)]:
        while pos < start:
            take = min(start - pos, RAW_LIMIT)
            spans.append((RAW, pos, take))
            pos += take
        if end > start:
            if spans and spans[-1][0] == SKIP and pos == start:
                typ, prev, count = spans.pop()
                spans.append((typ, prev, count + end - start))
            else:
                spans.append((SKIP, start, end - start))
            pos = end
    require(pos == blocks, "incomplete sparse layout")
    return blocks, free_count, spans


def layout(path):
    size = regular(path).st_size
    dump = subprocess.run(["dumpe2fs", str(path.resolve())], text=True,
                          capture_output=True, check=True,
                          env={**os.environ, "LC_ALL": "C", "DUMPE2FS_IGNORE_80COL": ""})
    require("while reading block bitmap" not in dump.stderr and
            "*** Run e2fsck now!" not in dump.stdout, "dumpe2fs bitmap read error")
    return layout_from_dump(dump.stdout, size)


def transfer(source, output, length):
    while length:
        n = min(length, IO)
        b = source.read(n)
        require(len(b) == n, "truncated image")
        output.write(b)
        length -= n


def pack(raw, sparse):
    blocks, free, spans = layout(raw)
    with raw.open("rb") as inp, sparse.open("xb") as out:
        out.write(HEADER.pack(MAGIC, 1, 0, HEADER.size, CHUNK.size, BLOCK, blocks, len(spans), 0))
        for typ, start, num in spans:
            length = num * BLOCK if typ == RAW else 0
            out.write(CHUNK.pack(typ, 0, num, CHUNK.size + length))
            if length:
                inp.seek(start * BLOCK)
                transfer(inp, out, length)
    print(f"Android sparse: {blocks} blocks, {free} proven free/DONT_CARE, "
          f"{blocks - free} RAW incl allocated zeros, 0 FILL; {sparse.stat().st_size} bytes")


def verify(raw, sparse, expanded):
    # simg2img supplies an independent decoder. Validate its allocated bytes
    # and exact sparse coverage before replacing its free areas with nonzero
    # bytes to simulate an old filesystem left behind by DONT_CARE.
    raw_stat, sparse_stat, expanded_stat = map(regular, (raw, sparse, expanded))
    require(len({(s.st_dev, s.st_ino) for s in (raw_stat, sparse_stat, expanded_stat)}) == 3,
            "raw, sparse and reconstructed files must be distinct")
    blocks, free, spans = layout(raw)
    require(expanded_stat.st_size == blocks * BLOCK, "wrong reconstructed size")
    with sparse.open("rb") as sp, raw.open("rb") as src, expanded.open("r+b") as dec:
        require(sp.read(HEADER.size) == HEADER.pack(
            MAGIC, 1, 0, HEADER.size, CHUNK.size, BLOCK, blocks, len(spans), 0),
            "wrong sparse header")
        for typ, start, num in spans:
            length = num * BLOCK
            require(sp.read(CHUNK.size) == CHUNK.pack(
                typ, 0, num, CHUNK.size + (length if typ == RAW else 0)),
                "unexpected sparse chunk (FILL, allocated block skip, or bad size)")
            dec.seek(start * BLOCK)
            if typ == RAW:
                src.seek(start * BLOCK)
                while length:
                    n = min(length, IO)
                    expected = src.read(n)
                    require(len(expected) == n and sp.read(n) == expected and dec.read(n) == expected,
                            f"allocated block mismatch at {start}")
                    length -= n
            else:
                # Free bytes need not be zero and are intentionally not read
                # from raw. They must not affect e2fsck or allocated content.
                while length:
                    n = min(length, IO)
                    dec.write(b"\xa5" * n)
                    length -= n
        require(not sp.read(1), "trailing sparse data")
    print(f"Verified all {blocks-free} allocated RAW blocks byte-for-byte; "
          f"seeded {free} skipped free blocks with stale 0xa5 data for e2fsck")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("raw", type=Path)
    p.add_argument("sparse", type=Path)
    p.add_argument("--verify", metavar="SIMG2IMG_OUTPUT", type=Path,
                   help="verify sparse and decoded image, seed free space for subsequent e2fsck")
    args = p.parse_args()
    if args.verify:
        verify(args.raw, args.sparse, args.verify)
    else:
        pack(args.raw, args.sparse)


if __name__ == "__main__":
    main()

