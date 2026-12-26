#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
R=$(realpath "$1")
[[ -s "$R/etc/debian_version" && "$R" != / ]] || exit 2
install -d "$R/etc/systemd/system/rmtfs.service.d" "$R/etc/systemd/system/ssh.service.d" \
  "$R/etc/NetworkManager/system-connections" "$R/etc/NetworkManager/conf.d" \
  "$R/etc/systemd/network" "$R/etc/ssh/sshd_config.d" "$R/etc/modprobe.d"
cat > "$R/usr/local/sbin/jz03-stock-firmware" <<'EOF'
#!/bin/bash
# Import only signed executable firmware blobs from the existing OEM FAT image.
# Never mount/modify modemst, fsg, fsc, persist or any calibration partition.
set -eu
FW=/usr/lib/firmware
M=/run/jz03-stock-modem
mkdir -p "$FW" "$M"
for i in {1..40}; do
  [[ -b /dev/disk/by-partlabel/modem ]] && break
  sleep .25
done
if [[ -b /dev/disk/by-partlabel/modem ]] &&
   mount -t vfat -o ro,nodev,nosuid,noexec /dev/disk/by-partlabel/modem "$M"; then
  trap 'umount "$M"' EXIT
  while IFS= read -r -d '' f; do
    name=${f##*/}; name=${name,,}
    [[ $name =~ ^(mba\.mbn|modem\.(mdt|b[0-9][0-9])|wcnss\.(mdt|b[0-9][0-9]))$ ]] || continue
    [[ -e "$FW/$name" ]] || install -m0644 "$f" "$FW/$name"
  done < <(find "$M" -maxdepth 3 -type f -print0)
  umount "$M"
  trap - EXIT
else
  echo 'Original modem FAT partition unavailable; install matching firmware offline.'
fi
if [[ -s "$FW/mba.mbn" && -s "$FW/modem.mdt" ]]; then
  modprobe qcom_q6v5_mss || echo 'MSS load failed; see kernel logs'
else
  echo 'Missing original MBA/modem firmware; not loading MSS'
fi
if [[ -s "$FW/wcnss.mdt" ]]; then
  modprobe qcom_wcnss_pil || echo 'WCNSS load failed; see kernel logs'
else
  echo 'Missing original WCNSS firmware; Wi-Fi/BT may be unavailable'
fi
EOF
chmod 0755 "$R/usr/local/sbin/jz03-stock-firmware"
cat > "$R/etc/modprobe.d/jz03-remoteproc.conf" <<'EOF'
# Don't autoload via modalias before stock firmware becomes available.
# jz03-stock-firmware explicitly loads the matching drivers.
blacklist qcom_q6v5_mss
blacklist qcom_wcnss_pil
EOF
cat > "$R/etc/systemd/system/jz03-stock-firmware.service" <<'EOF'
[Unit]
Description=Read-only import of JZ03 stock firmware and load remoteproc
After=local-fs.target systemd-udev-trigger.service systemd-modules-load.service
Before=rmtfs.service ModemManager.service bluetooth.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/jz03-stock-firmware
RemainAfterExit=yes
TimeoutStartSec=60
[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/systemd/system/rmtfs.service.d/jz03.conf" <<'EOF'
[Unit]
Wants=jz03-stock-firmware.service
After=jz03-stock-firmware.service
ConditionPathExists=/proc/device-tree/soc@0/modem@4080000
[Service]
ExecStart=
ExecStart=/usr/bin/rmtfs -r -P -s
ExecStartPre=/usr/bin/timeout 20 /bin/sh -c 'until test -e /dev/qcom_rmtfs_mem1 && test -e /sys/bus/platform/devices/4080000.modem/remoteproc/remoteproc*/state; do sleep 0.25; done'
EOF
# RNDIS only for first boot. No automatic ADB or insecure debug shell.
cat > "$R/usr/local/sbin/jz03-usb-network" <<'EOF'
#!/bin/bash
set -euo pipefail
modprobe libcomposite
modprobe usb_f_rndis
C=/sys/kernel/config/usb_gadget
G=$C/jz03
for i in {1..120}; do
  UDC=$(find /sys/class/udc -mindepth 1 -maxdepth 1 -printf '%f\n' | head -n1)
  [[ -n $UDC && -d $C ]] && break
  sleep .25
done
[[ -n $UDC && -d $C ]] || { echo 'No USB gadget / UDC'; exit 1; }
# Never unbind another gadget. If already active, leave it alone.
for other in "$C"/*/UDC; do
  [[ -f $other ]] || continue
  if [[ -n $(cat "$other") ]]; then
    [[ $other == "$G/UDC" ]] && exit 0
    echo 'Another USB gadget is active'; exit 1
  fi
done
mkdir -p "$G"
cd "$G"
echo 0x1d6b > idVendor
echo 0x0104 > idProduct
echo 0x0200 > bcdUSB
echo 0x0100 > bcdDevice
echo 0xEF > bDeviceClass
echo 0x02 > bDeviceSubClass
echo 0x01 > bDeviceProtocol
mkdir -p strings/0x409 configs/c.1/strings/0x409 functions/rndis.usb0
MID=$(cat /etc/machine-id)
[[ $MID =~ ^[0-9a-f]{32}$ ]] || exit 1
printf '%s\n' "$MID" > strings/0x409/serialnumber
echo JZ03 > strings/0x409/manufacturer
echo 'JZ03 USB Network' > strings/0x409/product
echo RNDIS > configs/c.1/strings/0x409/configuration
echo 250 > configs/c.1/MaxPower
# Locally administered unicast MACs, unique to each machine.
M=${MID:0:10}
MAC="${M:0:2}:${M:2:2}:${M:4:2}:${M:6:2}:${M:8:2}"
echo "02:$MAC" > functions/rndis.usb0/dev_addr
echo "06:$MAC" > functions/rndis.usb0/host_addr
echo 1 > os_desc/use
echo 0xcd > os_desc/b_vendor_code
echo MSFT100 > os_desc/qw_sign
echo RNDIS > functions/rndis.usb0/os_desc/interface.rndis/compatible_id
echo 5162001 > functions/rndis.usb0/os_desc/interface.rndis/sub_compatible_id
[[ -L configs/c.1/rndis.usb0 ]] || ln -s functions/rndis.usb0 configs/c.1/
[[ -L os_desc/c.1 ]] || ln -s configs/c.1 os_desc/
echo "$UDC" > UDC
EOF
chmod 0755 "$R/usr/local/sbin/jz03-usb-network"
cat > "$R/etc/systemd/system/jz03-usb-network.service" <<'EOF'
[Unit]
Description=JZ03 USB RNDIS management network
Requires=sys-kernel-config.mount
After=sys-kernel-config.mount systemd-udev-trigger.service
Before=NetworkManager.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/jz03-usb-network
RemainAfterExit=yes
TimeoutStartSec=45
[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/systemd/network/10-jz03-usb0.link" <<'EOF'
[Match]
OriginalName=usb0
[Link]
NamePolicy=keep
EOF
cat > "$R/etc/NetworkManager/conf.d/95-jz03-usb0.conf" <<'EOF'
[device-jz03-usb0]
match-device=interface-name:usb0
managed=1
EOF
cat > "$R/etc/NetworkManager/system-connections/jz03-usb.nmconnection" <<'EOF'
[connection]
id=jz03-usb
type=ethernet
interface-name=usb0
autoconnect=true

[ipv4]
method=shared
address1=192.168.77.1/24

[ipv6]
method=disabled
EOF
chmod 0600 "$R/etc/NetworkManager/system-connections/jz03-usb.nmconnection"
cat > "$R/etc/ssh/sshd_config.d/95-jz03.conf" <<'EOF'
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
EOF
cat > "$R/etc/systemd/system/jz03-ssh-hostkeys.service" <<'EOF'
[Unit]
Description=Generate unique SSH host keys on the device
Before=ssh.service
[Service]
Type=oneshot
ExecStart=/usr/bin/ssh-keygen -A
RemainAfterExit=yes
EOF
cat > "$R/etc/systemd/system/ssh.service.d/jz03-hostkeys.conf" <<'EOF'
[Unit]
Requires=jz03-ssh-hostkeys.service
After=jz03-ssh-hostkeys.service
EOF
chroot "$R" /usr/bin/systemctl --root=/ enable jz03-stock-firmware.service jz03-usb-network.service NetworkManager.service \
  ModemManager.service bluetooth.service ssh.service rmtfs.service
# No modem autoconnect profile, no Wi-Fi credentials, no default passwords.
touch "$R/etc/wbd-autostart.off"
