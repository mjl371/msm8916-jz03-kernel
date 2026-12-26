#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Grow only the currently mounted generated JZ03 root filesystem, never GPT.
set -euo pipefail
die() { echo "jz03-grow-rootfs: $*" >&2; exit 1; }
CONFIG=/etc/jz03-rootfs-grow.conf
MARK=/var/lib/jz03/rootfs-grown
[[ -r $CONFIG ]] || die "missing expected label/UUID/initial size"
mapfile -t values < "$CONFIG"
[[ ${#values[@]} == 3 ]] || die "invalid config"
LABEL=${values[0]}
UUID=${values[1]}
INITIAL=${values[2]}
[[ $LABEL =~ ^[A-Za-z0-9_.-]{1,36}$ && $UUID =~ ^[a-f0-9-]{36}$ && $INITIAL =~ ^[0-9]+$ ]] ||
    die "invalid root partition identity"
[[ $(findmnt -n -r -o FSTYPE --target /) == ext4 ]] || die "/ is not ext4"
OPTIONS=$(findmnt -n -r -o OPTIONS --target /)
[[ ,$OPTIONS, == *,rw,* ]] || die "/ is not mounted read-write"
for ((i=0; i<20; i++)); do
    [[ -b /dev/disk/by-partlabel/$LABEL ]] && break
    sleep .5
done
[[ -b /dev/disk/by-partlabel/$LABEL ]] || die "GPT label not found: $LABEL"
DEV=$(realpath -e "/dev/disk/by-partlabel/$LABEL")
[[ $(lsblk -dnro TYPE "$DEV") == part ]] || die "target is not a partition"
[[ $(lsblk -dnro PARTLABEL "$DEV") == "$LABEL" ]] || die "GPT label mismatch"
[[ $(lsblk -dnro MAJ:MIN "$DEV") == "$(findmnt -n -r -o MAJ:MIN --target /)" ]] ||
    die "matching label is not the mounted root device"
[[ $(blkid -p -s UUID -o value "$DEV") == "$UUID" ]] || die "filesystem UUID mismatch"
CAPACITY=$(blockdev --getsize64 "$DEV")
[[ $CAPACITY =~ ^[0-9]+$ ]] && (( CAPACITY >= INITIAL && CAPACITY <= 3537878528 )) ||
    die "unexpected root partition size: $CAPACITY; GPT left unchanged"
echo "jz03-grow-rootfs: online ext4 growth on mounted $DEV to its existing GPT capacity ($CAPACITY bytes)"
resize2fs "$DEV"
install -d -m 0755 "$(dirname "$MARK")"
touch "$MARK"
echo "jz03-grow-rootfs: complete (GPT unchanged)"

