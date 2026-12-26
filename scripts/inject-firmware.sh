#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Private offline operation, never operates on a real block partition.
set -euo pipefail
[[ $EUID == 0 && $# == 2 ]] || { echo "Usage: sudo bash $0 rootfs.ext4.img /path/to/own/firmware"; exit 2; }
IMG=$(realpath "$1")
SRC=$(realpath "$2")
[[ -f $IMG && -d $SRC && $SRC != / && $(blkid -p -s TYPE -o value "$IMG") == ext4 ]] || exit 2
[[ $(blkid -p -s LABEL -o value "$IMG") == jz03-rootfs ]] || { echo "Not generated JZ03 rootfs"; exit 2; }
M=$(mktemp -d)
cleanup() { if mountpoint -q "$M"; then umount "$M"; fi; rmdir "$M"; }
trap cleanup EXIT
mount -o loop,rw,nodev,nosuid,noexec "$IMG" "$M"
[[ -f $M/etc/debian_version && -d $M/usr/lib/firmware ]] || exit 2
count=0
while IFS= read -r -d '' f; do
  n=${f##*/}; n=${n,,}
  case "$n" in
    mba.mbn|modem.mdt|modem.b[0-9][0-9]|wcnss.mdt|wcnss.b[0-9][0-9])
      install -m0644 "$f" "$M/usr/lib/firmware/$n";;
    wcnss_qcom_wlan_nv.bin|wcnss_cfg.dat|wcnss_qcom_cfg.ini)
      # Preserve the relative directory of the same-device WLAN file.
      rel=${f#"$SRC"/}
      install -D -m0644 "$f" "$M/usr/lib/firmware/$rel";;
    *) continue;;
  esac
  count=$((count+1))
done < <(find "$SRC" -type f -print0)
(( count > 0 )) || { echo "No supported firmware blobs found"; exit 2; }
sync
echo "Copied $count private firmware files to the offline image. No physical partition was touched."
