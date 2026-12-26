#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Run on the target Debian installation. No flashing, reboot or live USB reset.
set -eu
test "$(id -u)" = 0 || { echo "Run as root" >&2; exit 1; }
test -x /usr/sbin/mobian-usb-gadget
test -x /usr/bin/rmtfs
systemctl cat rmtfs.service | grep -q '^ExecStart=/usr/bin/rmtfs -r -P -s$' || {
    echo "Review the local rmtfs service. Expected read-only partition mode." >&2
    exit 1
}
systemctl cat mobian-usb-gadget.service >/dev/null
dir=/etc/systemd/system
mkdir -p "$dir/mobian-usb-gadget.service.d" "$dir/rmtfs.service.d" /etc/NetworkManager/conf.d
cat > "$dir/mobian-usb-gadget.service.d/618-modules.conf" <<'UNIT'
[Service]
ExecStartPre=/bin/sh -ec 'if [ -d /proc/device-tree/usb-id ]; then modprobe libcomposite; modprobe usb_f_fs; modprobe usb_f_rndis; fi'
UNIT
cat > /etc/NetworkManager/conf.d/95-jz03-usb0.conf <<'CONF'
[device-jz03-usb0]
match-device=interface-name:usb0
managed=1
CONF
cat > "$dir/rmtfs.service.d/jz03-modem.conf" <<'UNIT'
[Unit]
ConditionPathExists=/proc/device-tree/soc@0/modem@4080000
After=systemd-modules-load.service

[Service]
ExecStartPre=/usr/bin/timeout 15 /bin/sh -c 'until test -e /dev/qcom_rmtfs_mem1 && test -e /sys/bus/platform/devices/4080000.modem/remoteproc/remoteproc*/state; do sleep 0.25; done'
UNIT
systemctl daemon-reload
systemctl enable rmtfs mobian-usb-gadget
if systemctl cat zramswap.service >/dev/null 2>&1; then systemctl disable zramswap; fi
touch /etc/wbd-autostart.off
echo "Next boot: USB network + ADB, read-only rmtfs only with MSS, zramswap disabled."
