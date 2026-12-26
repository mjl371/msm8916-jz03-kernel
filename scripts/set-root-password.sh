#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Privately provision a password into a downloaded RAW JZ03 ext4 image.
# No block devices, no password in arguments, repository, or workflow artifacts.
set -euo pipefail
[[ $EUID == 0 && -t 0 ]] || { echo 'Run with sudo from an interactive Linux terminal.'; exit 2; }
IMG=$(realpath "$1")
[[ -f "$IMG" && ! -b "$IMG" && $(blkid -p -s TYPE -o value "$IMG") == ext4 ]] || { echo 'Provide a raw ext4 image file'; exit 2; }
M=$(mktemp -d /tmp/jz03-passwd.XXXXXXXX)
cleanup() { if mountpoint -q "$M"; then umount "$M"; fi; rmdir "$M"; }
trap cleanup EXIT
mount -o loop,nodev,nosuid,noexec "$IMG" "$M"
grep -qx jz03 "$M/etc/hostname"
test -f "$M/etc/shadow" && test ! -L "$M/etc/shadow"
echo 'Set the local root password; do not share the modified image.'
HASH=$(openssl passwd -6)
printf '%s\n' "$HASH" | python3 -c '
import os, sys, stat, tempfile
from pathlib import Path
p=Path(sys.argv[1])
h=sys.stdin.readline().strip()
if not h.startswith("$6$") or ":" in h or len(h)<30:
    raise SystemExit("Unexpected password hash format")
st=p.stat()
lines=p.read_text().splitlines(keepends=True)
count=0
for i,line in enumerate(lines):
    if line.startswith("root:"):
        fields=line.rstrip("\n").split(":")
        if len(fields)!=9: raise SystemExit("Unexpected shadow format")
        fields[1]=h
        lines[i]=":".join(fields)+"\n"
        count+=1
if count!=1: raise SystemExit("Root shadow entry not unique")
fd,tmp=tempfile.mkstemp(prefix=".jz03-shadow-",dir=p.parent)
try:
    os.fchown(fd,st.st_uid,st.st_gid)
    os.fchmod(fd,stat.S_IMODE(st.st_mode))
    with os.fdopen(fd,"w") as f:
        f.writelines(lines); f.flush(); os.fsync(f.fileno())
    os.replace(tmp,p)
finally:
    if os.path.exists(tmp): os.unlink(tmp)
' "$M/etc/shadow"
unset HASH
sync
echo 'Root password provisioned in your private image.'
