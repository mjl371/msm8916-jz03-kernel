#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Work on a RAW regular ext4 file only (Linux or WSL); no block devices.
set -euo pipefail
IMG=$(realpath "$1")
KEY=$(realpath "$2")
[[ -f "$IMG" && ! -b "$IMG" && -f "$KEY" ]] || { echo 'Use a regular ext4 file and .pub key'; exit 2; }
[[ $(blkid -p -s TYPE -o value "$IMG") == ext4 ]] || exit 2
ssh-keygen -l -f "$KEY" >/dev/null
[[ $(grep -cve '^[[:space:]]*$' "$KEY") == 1 ]] || { echo 'Provide one public key'; exit 2; }
# Mount only this image on a private temporary loopback target.
M=$(mktemp -d /tmp/jz03-key.XXXXXXXX)
cleanup() { if mountpoint -q "$M"; then umount "$M"; fi; rmdir "$M"; }
trap cleanup EXIT
mount -o loop,nodev,nosuid,noexec "$IMG" "$M"
grep -q '^jz03$' "$M/etc/hostname"
install -d -m0700 -o 0 -g 0 "$M/root/.ssh"
[[ ! -e "$M/root/.ssh/authorized_keys" ]] || { echo 'Existing authorized_keys: refusing to replace'; exit 2; }
install -m0600 -o 0 -g 0 "$KEY" "$M/root/.ssh/authorized_keys"
sync
echo 'SSH key installed into image. Keep its corresponding private key.'
