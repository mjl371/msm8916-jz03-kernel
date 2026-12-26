#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Physical USB serial root rescue, temporary boot only. eMMC is read-only.
set -euo pipefail
OUT=$(realpath -m "$1")
UUID=$2
LABEL=$3
[[ ! -e $OUT && $UUID =~ ^[a-f0-9-]{36}$ && $LABEL =~ ^[A-Za-z0-9_.-]{1,36}$ ]]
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
log() { echo "$*"; echo "JZ03-USB-RESCUE: $*" > /dev/kmsg; }
LED=""
for x in /sys/class/leds/green:wlan* /sys/class/leds/green:*; do
    [ -w "$x/brightness" ] || continue
    LED=$x; break
done
[ -z "$LED" ] || echo none > "$LED/trigger" 2>/dev/null
fail() {
    log "failure $1: $2"
    while :; do
        if [ -n "$LED" ]; then
            for j in $($B seq 1 "$1"); do
                $B cat "$LED/max_brightness" > "$LED/brightness"
                $B sleep 1
                echo 0 > "$LED/brightness"
                $B sleep 1
            done
        fi
        $B sleep 4
    done
}
DEV=""
for i in $($B seq 1 30); do
    for u in /sys/class/block/mmcblk0p*/uevent; do
        [ -r "$u" ] || continue
        if $B grep -qx 'PARTNAME=EXPECTED_LABEL' "$u"; then
            name=$($B sed -n 's/^DEVNAME=//p' "$u")
            [ -b "/dev/$name" ] && DEV="/dev/$name"
        fi
    done
    [ -n "$DEV" ] && break
    $B sleep 1
done
[ -n "$DEV" ] || fail 1 "rootfs missing"
$B mkdir -p /mnt
$B mount -t ext4 -o ro,noload "$DEV" /mnt || fail 2 "read-only rootfs mount failed"
actual=$($B dd if="$DEV" bs=1 skip=1128 count=16 2>/dev/null | $B od -An -tx1 | $B tr -d ' \n\r\t')
[ "$actual" = EXPECTED_UUID ] || fail 2 "unexpected rootfs UUID"
$B mount -o bind /proc /mnt/proc || fail 3 "bind proc"
$B mount -o bind /sys /mnt/sys || fail 3 "bind sys"
$B mount -o bind /dev /mnt/dev || fail 3 "bind dev"
$B mount -t tmpfs -o mode=0755 tmpfs /mnt/run || fail 3 "tmpfs run"
$B chroot /mnt /usr/sbin/modprobe libcomposite || fail 3 "libcomposite"
$B chroot /mnt /usr/sbin/modprobe usb_f_acm || fail 3 "usb_f_acm"
$B mount -t configfs none /sys/kernel/config || fail 3 "configfs"
G=/sys/kernel/config/usb_gadget/jz03_rescue
$B mkdir -p "$G" || fail 3 "gadget create"
cd "$G" || fail 3 "gadget cd"
echo 0x0525 > idVendor
echo 0xa4a7 > idProduct
echo 0x0200 > bcdUSB
echo 0x0100 > bcdDevice
echo 0x02 > bDeviceClass
echo 0x00 > bDeviceSubClass
echo 0x00 > bDeviceProtocol
$B mkdir -p strings/0x409 configs/c.1/strings/0x409 functions/acm.usb0 || fail 3 "ACM gadget"
echo JZ03-RESCUE > strings/0x409/serialnumber
echo JZ03 > strings/0x409/manufacturer
echo 'JZ03 USB Rescue Serial' > strings/0x409/product
echo 'Read-only recovery console' > configs/c.1/strings/0x409/configuration
echo 100 > configs/c.1/MaxPower
$B ln -s "$G/functions/acm.usb0" "$G/configs/c.1/acm.usb0" || fail 3 "ACM link"
UDC=""
for i in $($B seq 1 20); do
    for u in /sys/class/udc/*; do [ -e "$u" ] && UDC=${u##*/} && break; done
    [ -n "$UDC" ] && break
    $B sleep 1
done
[ -n "$UDC" ] || fail 4 "UDC absent"
echo "$UDC" > UDC || fail 4 "UDC bind"
for i in $($B seq 1 10); do [ -c /dev/ttyGS0 ] && break; $B sleep 1; done
[ -c /dev/ttyGS0 ] || fail 5 "ttyGS0 absent"
[ -z "$LED" ] || $B cat "$LED/max_brightness" > "$LED/brightness"
log "CDC ACM bound; rootfs remains read-only"
while :; do
    (
        exec </dev/ttyGS0 >/dev/ttyGS0 2>&1
        $B sleep 1
        echo 'JZ03 temporary physical USB rescue. /mnt is read-only.'
        echo '=== Persistent logs from installed Debian ==='
        $B chroot /mnt /usr/bin/journalctl --no-pager -n 150 -u ssh.service -u jz03-ssh-hostkeys.service -u jz03-debug-firewall.service -u jz03-adbd.service -u jz03-usb-network.service -u jz03-usb-bind.service
        echo '=== End logs; interactive rescue shell ==='
        echo 'Use: chroot /mnt /bin/bash'
        export PS1='jz03-rescue# '
        $B sh -i
    )
    $B sleep 1
done
EOF
sed -i 's/EXPECTED_UUID/'"${UUID//-/}"'/g; s/EXPECTED_LABEL/'"$LABEL"'/g' "$D/init"
chmod 0755 "$D/init"
sh -n "$D/init"
(cd "$D"; find . -print0 | sort -z | cpio --null -o -H newc --owner=0:0) | gzip -9 > "$OUT"
