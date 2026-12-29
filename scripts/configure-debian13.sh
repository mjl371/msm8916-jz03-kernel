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
  echo 'No modem FAT in GPT. Using firmware from rootfs; inject matching files offline if missing.'
fi
if [[ -s "$FW/mba.mbn" && -s "$FW/modem.mdt" ]]; then
  modprobe qcom_q6v5_mss || echo 'MSS load failed; see kernel logs'
else
  echo 'Missing original MBA/modem firmware; not loading MSS'
fi
if [[ -s "$FW/updates/wcnss.mdt" || -s "$FW/wcnss.mdt" ]]; then
  modprobe qcom_wcnss_pil || echo 'WCNSS load failed; see kernel logs'
else
  echo 'Missing WCNSS firmware; Wi-Fi/BT may be unavailable'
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
ConditionPathExists=/usr/lib/firmware/mba.mbn
ConditionPathExists=/usr/lib/firmware/modem.mdt
[Service]
ExecStart=
ExecStart=/usr/bin/rmtfs -r -P -s
ExecStartPre=/usr/bin/timeout 20 /bin/sh -c 'until test -e /dev/qcom_rmtfs_mem1 && test -e /sys/bus/platform/devices/4080000.modem/remoteproc/remoteproc*/state; do sleep 0.25; done'
EOF
# Lab-only dual function USB RNDIS and ADB; one UDC, no network ADB.
cat > "$R/usr/local/sbin/jz03-usb-network" <<'EOF'
#!/bin/bash
set -euo pipefail
modprobe libcomposite
modprobe usb_f_rndis
modprobe usb_f_fs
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
echo RNDIS+ADB > configs/c.1/strings/0x409/configuration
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
# Prepare FunctionFS before adbd starts. Binding happens only after descriptors
# become ready; RNDIS-only remains a fallback if FunctionFS/adbd fails.
mkdir -p functions/ffs.adb /dev/usb-ffs/adb
if mountpoint -q /dev/usb-ffs/adb || mount -t functionfs adb /dev/usb-ffs/adb; then
  [[ -L configs/c.1/ffs.adb ]] || ln -s functions/ffs.adb configs/c.1/
else
  echo 'FunctionFS mount failed; falling back to RNDIS only'
fi
EOF
chmod 0755 "$R/usr/local/sbin/jz03-usb-network"
cat > "$R/usr/local/sbin/jz03-usb-bind" <<'EOF'
#!/bin/bash
set -euo pipefail
cd /sys/kernel/config/usb_gadget/jz03
[[ -z $(cat UDC) ]] || exit 0
UDC=$(find /sys/class/udc -mindepth 1 -maxdepth 1 -printf '%f\n' | head -n1)
[[ -n $UDC ]] || exit 1
if [[ -L configs/c.1/ffs.adb ]]; then
  for i in {1..40}; do
    [[ $(cat functions/ffs.adb/ready 2>/dev/null || echo 0) == 1 ]] && break
    sleep .25
  done
  if [[ $(cat functions/ffs.adb/ready 2>/dev/null || echo 0) == 1 ]]; then
    if echo "$UDC" > UDC; then
      echo 'RNDIS + ADB bound'
      exit 0
    fi
  fi
  echo 'ADB not ready or composite binding failed; bind RNDIS only'
  rm configs/c.1/ffs.adb
fi
echo RNDIS > configs/c.1/strings/0x409/configuration
echo "$UDC" > UDC
EOF
chmod 0755 "$R/usr/local/sbin/jz03-usb-bind"
cat > "$R/etc/systemd/system/jz03-debug-firewall.service" <<'EOF'
[Unit]
Description=Restrict lab debug network access
After=systemd-modules-load.service nftables.service
Before=jz03-adbd.service ssh.service
[Service]
Type=oneshot
ExecStart=/usr/sbin/nft -f /etc/jz03-debug.nft
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/jz03-debug.nft" <<'EOF'
table inet jz03_debug {
  chain input {
    type filter hook input priority -50; policy accept;
    tcp dport 5555 drop
    iifname != "usb0" ip daddr 192.168.68.1 tcp dport 22 drop
  }
}
EOF
cat > "$R/etc/systemd/system/jz03-adbd.service" <<'EOF'
[Unit]
Description=JZ03 USB-only ADB root daemon (lab image)
Requires=jz03-usb-network.service jz03-debug-firewall.service
After=jz03-usb-network.service jz03-debug-firewall.service
Before=jz03-usb-bind.service
[Service]
Type=notify
User=root
Group=root
Environment=ADBD_PORT=0
Environment=HOME=/root
Environment=SHELL=/bin/bash
ExecStartPre=/usr/bin/mountpoint -q /dev/usb-ffs/adb
ExecStartPre=/usr/bin/test -e /dev/usb-ffs/adb/ep0
ExecStart=/usr/lib/android-sdk/platform-tools/adbd
# Prevent accidental default TCP ADB listener if ep0 is lost.
SocketBindDeny=ipv4:tcp:5555
SocketBindDeny=ipv6:tcp:5555
TimeoutStartSec=20
[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/systemd/system/jz03-usb-bind.service" <<'EOF'
[Unit]
Description=Bind JZ03 composite USB gadget or RNDIS fallback
Requires=jz03-usb-network.service
Wants=jz03-adbd.service
After=jz03-usb-network.service jz03-adbd.service
Before=NetworkManager.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/jz03-usb-bind
RemainAfterExit=yes
TimeoutStartSec=20
[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/systemd/system/jz03-usb-network.service" <<'EOF'
[Unit]
Description=Prepare JZ03 USB RNDIS and ADB gadget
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
address1=192.168.68.1/24

[ipv6]
method=disabled
EOF
chmod 0600 "$R/etc/NetworkManager/system-connections/jz03-usb.nmconnection"
# Generate a WPA2/CCMP AP using the target Debian NetworkManager parser, without
# starting NetworkManager in the build container or binding to a host device.
# AP/STA share the JZ03 Wi-Fi radio; prefer a later user-created STA profile.
chroot "$R" /usr/bin/nmcli --offline connection add type wifi ifname '*' \
  con-name jz03-hotspot ssid JZ03 connection.autoconnect yes \
  connection.autoconnect-priority -10 802-11-wireless.mode ap \
  802-11-wireless.band bg 802-11-wireless.channel 6 \
  802-11-wireless.cloned-mac-address permanent \
  802-11-wireless-security.key-mgmt wpa-psk \
  802-11-wireless-security.proto rsn \
  802-11-wireless-security.pairwise ccmp \
  802-11-wireless-security.group ccmp \
  802-11-wireless-security.psk JZ038916 \
  ipv4.method shared ipv4.addresses 10.77.0.1/24 ipv6.method disabled \
  > "$R/etc/NetworkManager/system-connections/jz03-hotspot.nmconnection"
chmod 0600 "$R/etc/NetworkManager/system-connections/jz03-hotspot.nmconnection"
cat > "$R/etc/ssh/sshd_config.d/95-jz03.conf" <<'EOF'
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
EOF
# Match placed at END of the main configuration, not in the early Include.
cat >> "$R/etc/ssh/sshd_config" <<'EOF'

# Lab password authentication only over directly connected RNDIS.
Match User root Address 192.168.68.0/24 LocalAddress 192.168.68.1
    PermitRootLogin yes
    PasswordAuthentication yes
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
Requires=jz03-ssh-hostkeys.service jz03-debug-firewall.service
After=jz03-ssh-hostkeys.service jz03-debug-firewall.service
EOF
# A visible milestone independent of USB/network: green on means PID1 reached
# the local filesystem. The boot-probe image blinks green instead.
cat > "$R/usr/local/sbin/jz03-boot-stage" <<'EOF'
#!/bin/bash
set -eu
echo 'JZ03: Debian userspace mounted root filesystem' > /dev/kmsg
for led in /sys/class/leds/green:wlan* /sys/class/leds/green:*; do
  [[ -w $led/brightness ]] || continue
  echo none > "$led/trigger" 2>/dev/null || true
  cat "$led/max_brightness" > "$led/brightness"
  break
done
EOF
chmod 0755 "$R/usr/local/sbin/jz03-boot-stage"
cat > "$R/etc/systemd/system/jz03-boot-stage.service" <<'EOF'
[Unit]
Description=Indicate Debian root filesystem reached userspace
After=local-fs.target
Before=jz03-usb-network.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/jz03-boot-stage
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
EOF
install -d "$R/var/log/journal" "$R/etc/systemd/journald.conf.d"
cat > "$R/etc/systemd/journald.conf.d/90-jz03.conf" <<'EOF'
[Journal]
Storage=persistent
SystemMaxUse=32M
RuntimeMaxUse=8M
EOF
chroot "$R" /usr/bin/systemctl --root=/ enable jz03-boot-stage.service
# Mask the vendor stand-alone gadget service; only our composite owns the UDC.
chroot "$R" /usr/bin/systemctl --root=/ disable adbd.service
chroot "$R" /usr/bin/systemctl --root=/ mask adbd.service
chroot "$R" /usr/bin/systemctl --root=/ enable jz03-stock-firmware.service jz03-usb-network.service \
  jz03-adbd.service jz03-usb-bind.service jz03-debug-firewall.service NetworkManager.service \
  ModemManager.service bluetooth.service ssh.service rmtfs.service
# Validate actual installed OpenSSH rules against local and remote contexts.
mkdir -p "$R/run/sshd"
chroot "$R" /usr/sbin/sshd -t
local_conf=$(chroot "$R" /usr/sbin/sshd -T -C user=root,host=jz03,addr=192.168.68.2,laddr=192.168.68.1)
remote_conf=$(chroot "$R" /usr/sbin/sshd -T -C user=root,host=jz03,addr=10.0.0.2,laddr=10.0.0.1)
wrong_local_conf=$(chroot "$R" /usr/sbin/sshd -T -C user=root,host=jz03,addr=192.168.68.2,laddr=10.0.0.1)
wifi_conf=$(chroot "$R" /usr/sbin/sshd -T -C user=root,host=jz03,addr=10.77.0.2,laddr=10.77.0.1)
grep -qx 'passwordauthentication yes' <<< "$local_conf"
grep -qx 'permitrootlogin yes' <<< "$local_conf"
grep -qx 'passwordauthentication no' <<< "$remote_conf"
grep -qx 'passwordauthentication no' <<< "$wrong_local_conf"
grep -qx 'passwordauthentication no' <<< "$wifi_conf"
grep -qx 'pubkeyauthentication yes' <<< "$wifi_conf"
# Consistent Bash colors for SSH/ADB terminals and future local users.
# Keep scripted/non-interactive sessions and NO_COLOR terminals clean.
cat > "$R/etc/jz03-bash-colors" <<'EOF'
if [[ $- == *i* && -t 1 && -n ${TERM:-} && ${TERM:-} != dumb && -z ${NO_COLOR:-} ]]; then
  PS1='\[\e[01;32m\]\u@\h\[\e[00m\]:\[\e[01;34m\]\w\[\e[00m\]\$ '
  if command -v dircolors >/dev/null 2>&1; then
    eval "$(dircolors -b)"
  fi
  alias ls='ls --color=auto'
  alias grep='grep --color=auto'
fi
EOF
for rc in "$R/root/.bashrc" "$R/etc/skel/.bashrc"; do
  if ! grep -Fqx '. /etc/jz03-bash-colors' "$rc" 2>/dev/null; then
    printf '\n# JZ03 interactive prompt colors\n. /etc/jz03-bash-colors\n' >> "$rc"
  fi
  bash -n "$rc"
done
bash -n "$R/etc/jz03-bash-colors"
# No modem autoconnect profile or Wi-Fi credentials.
touch "$R/etc/wbd-autostart.off"
