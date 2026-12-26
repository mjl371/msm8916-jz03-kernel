#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Native aarch64 host. This probe never mounts or writes the eMMC.
set -euo pipefail
OUT=$(realpath -m "$1")
[[ ! -e $OUT ]]
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
install -d "$D"/{bin,dev,proc,sys}
install -m0755 "$(command -v busybox)" "$D/bin/busybox"
ln -s busybox "$D/bin/sh"
cat > "$D/init" <<'EOF'
#!/bin/sh
B=/bin/busybox
$B mount -t proc proc /proc
$B mount -t sysfs sysfs /sys
$B mount -t devtmpfs devtmpfs /dev
exec >/dev/console 2>&1
echo 'JZ03 BOOT PROBE: kernel started; eMMC not mounted'
echo 'JZ03 BOOT PROBE: kernel started; eMMC not mounted' > /dev/kmsg
for x in /sys/class/leds/green:wlan* /sys/class/leds/green:*; do
    [ -w "$x/brightness" ] || continue
    LED=$x
    break
done
if [ -n "${LED:-}" ]; then
    echo none > "$LED/trigger" 2>/dev/null || :
fi
while :; do
    echo 'JZ03 BOOT PROBE: detected block devices:'
    $B cat /proc/partitions
    if [ -n "${LED:-}" ]; then
        $B cat "$LED/max_brightness" > "$LED/brightness"
        $B sleep 1
        echo 0 > "$LED/brightness"
    fi
    $B sleep 1
done
EOF
chmod 0755 "$D/init"
(cd "$D"; find . -print0 | sort -z | cpio --null -o -H newc --owner=0:0) | gzip -9 > "$OUT"
