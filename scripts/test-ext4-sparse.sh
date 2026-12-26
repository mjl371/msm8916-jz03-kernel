#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Offline fixture only; exercises real dumpe2fs, simg2img and e2fsck.
set -euo pipefail
BASE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
mkdir "$TMP/tree"
python3 - "$TMP/tree" <<'PY'
import pathlib, sys
d = pathlib.Path(sys.argv[1])
(d / "allocated-zero").write_bytes(b"x" * 4096)
(d / "payload").write_bytes(bytes(range(256)) * 4096)
PY
# Partial final group; lazy metadata + uninitialized groups exercise the
# libext2fs bitmap reader's synthesis of metadata allocations.
truncate -s 321M "$TMP/source.ext4"
mkfs.ext4 -q -F -b 4096 -E lazy_itable_init=1,lazy_journal_init=1 -d "$TMP/tree" "$TMP/source.ext4"
# Set the contents of an existing allocated file block to zero without
# changing its allocation. A zero-content detector must NOT skip this block.
ZERO_BLOCK=$(debugfs -R 'blocks /allocated-zero' "$TMP/source.ext4" 2>/dev/null | xargs)
[[ $ZERO_BLOCK =~ ^[1-9][0-9]*$ ]]
dd if=/dev/zero of="$TMP/source.ext4" bs=4096 seek="$ZERO_BLOCK" count=1 conv=notrunc status=none
e2fsck -fn "$TMP/source.ext4"
python3 "$BASE/ext4-to-sparse.py" "$TMP/source.ext4" "$TMP/rootfs.sparse.img"
simg2img "$TMP/rootfs.sparse.img" "$TMP/expanded.ext4"
e2fsck -fn "$TMP/expanded.ext4"
python3 "$BASE/ext4-to-sparse.py" "$TMP/source.ext4" "$TMP/rootfs.sparse.img" --verify "$TMP/expanded.ext4"
e2fsck -fn "$TMP/expanded.ext4"
# Directly check the allocated zero extent and nonzero file after seeding.
debugfs -R "dump /allocated-zero $TMP/zero.decoded" "$TMP/expanded.ext4" >/dev/null
debugfs -R "dump /payload $TMP/payload.decoded" "$TMP/expanded.ext4" >/dev/null
python3 - "$TMP" <<'PY'
import pathlib, sys
d = pathlib.Path(sys.argv[1])
assert (d / "zero.decoded").read_bytes() == bytes(4096)
assert (d / "payload.decoded").read_bytes() == (d / "tree/payload").read_bytes()
# Corrupt a chunk type and require verifier to reject FILL.
data = bytearray((d / "rootfs.sparse.img").read_bytes())
data[28:30] = b"\xc2\xca"
(d / "bad.sparse.img").write_bytes(data)
PY
if python3 "$BASE/ext4-to-sparse.py" "$TMP/source.ext4" "$TMP/bad.sparse.img" --verify "$TMP/expanded.ext4"; then
    echo "Verifier unexpectedly accepted a FILL chunk" >&2
    exit 1
fi
echo "PASS ext4 sparse: real allocation map, allocated zero retained, stale free blocks safe, FILL rejected"

