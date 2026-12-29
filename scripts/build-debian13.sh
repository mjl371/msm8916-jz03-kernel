#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Native arm64 build; never touches device block partitions.
set -euo pipefail
[[ $EUID == 0 && $(uname -m) == aarch64 ]] || { echo "Run as root on native arm64 Linux"; exit 2; }
BASE=$(cd "$(dirname "$0")/.." && pwd)
KERNEL=$(realpath "$1")
OUT=$(realpath -m "$2")
SIZE=${ROOTFS_MIB:-768}
LABEL=${ROOTFS_PARTLABEL:-rootfs}
BOOT_MIB=${BOOT_PARTITION_MIB:-64}
[[ $LABEL =~ ^[a-zA-Z0-9_.-]{1,36}$ ]] || { echo "Invalid ROOTFS_PARTLABEL"; exit 2; }
[[ $SIZE =~ ^[0-9]+$ ]] && (( SIZE >= 768 && SIZE <= 3373 )) || { echo "ROOTFS_MIB must be 768..3373 (confirmed target GPT rootfs: 3537878528 bytes)"; exit 2; }
mkdir -p "$OUT"
[[ -z $(find "$OUT" -mindepth 1 -print -quit) ]] || { echo "Output must be empty"; exit 2; }
(cd "$KERNEL"; sha256sum -c SHA256SUMS)
REL=$(cat "$KERNEL/kernel-release.txt")
[[ $REL =~ ^[0-9]+\.[0-9]+\.[0-9]+-jz03-4g-b[0-9]+$ ]] || { echo "Expected current JZ03 4G kernel"; exit 2; }
for opt in BLK_DEV_INITRD RD_GZIP MMC MMC_BLOCK MMC_SDHCI MMC_SDHCI_PLTFM MMC_SDHCI_MSM EXT4_FS EFI_PARTITION DEVTMPFS DEVTMPFS_MOUNT USB_GADGET NETFILTER_ADVANCED NF_TABLES NF_TABLES_INET NF_TABLES_IPV4 NF_TABLES_IPV6 NETFILTER_NETLINK NF_NAT_MASQUERADE PINCTRL_MSM8916 REGULATOR_QCOM_SMD_RPM QCOM_CLK_SMD_RPM QCOM_SMD_RPM; do
  grep -qx "CONFIG_$opt=y" "$KERNEL/kernel.config"
done
# Require the upstream regulatory signature policy and the matching public keys.
grep -qx 'CONFIG_CFG80211=m' "$KERNEL/kernel.config"
grep -qx 'CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=y' "$KERNEL/kernel.config"
grep -qx 'CONFIG_CFG80211_USE_KERNEL_REGDB_KEYS=y' "$KERNEL/kernel.config"
# Hidden string Kconfig may be omitted entirely; reject any nonempty extra key directory.
if grep -qE '^CONFIG_CFG80211_EXTRA_REGDB_KEYDIR="[^"]' "$KERNEL/kernel.config"; then
  echo "Unexpected extra regulatory trust anchors" >&2
  exit 1
fi
test -s "$KERNEL/regdb-trusted-certs.pem"
# Reject incompatible kernel artifacts before creating a Debian image.
for opt in NF_CONNTRACK NF_NAT NFT_CT NFT_NAT NFT_MASQ NFT_REJECT NFT_REJECT_IPV4 NFT_REJECT_IPV6 NFT_REJECT_INET NF_REJECT_IPV4 NF_REJECT_IPV6 NF_CONNTRACK_FTP NF_CONNTRACK_IRC NF_CONNTRACK_SIP NF_CONNTRACK_TFTP NF_CONNTRACK_PPTP NF_CONNTRACK_H323 NF_NAT_FTP NF_NAT_IRC NF_NAT_SIP NF_NAT_TFTP NF_NAT_PPTP NF_NAT_H323; do
  grep -qx "CONFIG_$opt=m" "$KERNEL/kernel.config" || { echo "Missing required shared-network CONFIG_$opt=m" >&2; exit 2; }
done
ROOT=$(mktemp -d /tmp/jz03-rootfs.XXXXXXXX)
chmod 0755 "$ROOT" # Target root directory must be traversable by _apt and non-root users.
cleanup() {
  for m in dev/pts dev sys proc; do mountpoint -q "$ROOT/$m" && umount "$ROOT/$m" || true; done
  if ! grep -Fq " $ROOT/" /proc/mounts; then rm -rf -- "$ROOT"; fi
}
trap cleanup EXIT
UUID=$(cat /proc/sys/kernel/random/uuid)
BOOTSTRAP=${BOOTSTRAP_MIRROR:-https://deb.debian.org/debian}
debootstrap --arch=arm64 --variant=minbase --include=ca-certificates --keyring=/usr/share/keyrings/debian-archive-keyring.gpg trixie "$ROOT" "$BOOTSTRAP"
cat > "$ROOT/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod 0755 "$ROOT/usr/sbin/policy-rc.d"
mkdir -p "$ROOT/etc/apt/sources.list.d"
rm -f "$ROOT/etc/apt/sources.list.d/"*.sources
cat > "$ROOT/etc/apt/sources.list" <<'EOF'
deb https://deb.debian.org/debian trixie main contrib non-free non-free-firmware
deb https://deb.debian.org/debian trixie-updates main contrib non-free non-free-firmware
deb https://security.debian.org/debian-security trixie-security main contrib non-free non-free-firmware
EOF
mount -t proc proc "$ROOT/proc"
mount -t sysfs -o ro sysfs "$ROOT/sys"
mount --bind /dev "$ROOT/dev"
mount --bind /dev/pts "$ROOT/dev/pts"
# Debian firmware-qcom-soc includes hundreds of MiB from unrelated modern SoCs.
# Retain APQ8016 family support, Adreno 3xx, and MSM8916 Venus 1.8, plus package
# copyright/docs. Device-specific modem and calibration files remain privately injected.
mkdir -p "$ROOT/etc/dpkg/dpkg.cfg.d"
cat > "$ROOT/etc/dpkg/dpkg.cfg.d/90-jz03-firmware" <<'EOF'
path-exclude=/usr/lib/firmware/qcom/*
path-include=/usr/lib/firmware/qcom/apq8016
path-include=/usr/lib/firmware/qcom/apq8016/*
path-include=/usr/lib/firmware/qcom/msm8916
path-include=/usr/lib/firmware/qcom/msm8916/*
path-include=/usr/lib/firmware/qcom/venus-1.8
path-include=/usr/lib/firmware/qcom/venus-1.8/*
path-include=/usr/lib/firmware/qcom/a300_*
path-include=/usr/lib/firmware/qcom/a330_*
EOF
chroot "$ROOT" apt-get update
# Install the requested CLI tools without recommended packages (ca-certificates
# is already part of minbase initialization and the base package set).
tools=(nano vim-tiny jq wget tcpdump iperf3 htop lsof rsync unzip zstd)
printf 'iperf3 iperf3/start_daemon boolean false\n' | chroot "$ROOT" debconf-set-selections
chroot "$ROOT" env DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
  systemd-sysv systemd-timesyncd tzdata udev dbus kmod initramfs-tools e2fsprogs dosfstools ca-certificates \
  openssh-server iproute2 iputils-ping network-manager dnsmasq-base nftables \
  bluez iw wireless-regdb wpasupplicant rfkill modemmanager libqmi-utils qrtr-tools rmtfs adbd \
  firmware-qcom-soc usbutils evtest v4l-utils curl sudo "${tools[@]}"
# Do not expose a persistent iperf3 test server on the Wi-Fi hotspot.
if [[ -f "$ROOT/usr/lib/systemd/system/iperf3.service" || -f "$ROOT/lib/systemd/system/iperf3.service" ]]; then
  chroot "$ROOT" systemctl --root=/ disable iperf3.service
  if chroot "$ROOT" systemctl --root=/ is-enabled iperf3.service; then
    echo "iperf3 service must not be enabled by default" >&2
    exit 1
  fi
fi
for pkg in "${tools[@]}" ca-certificates wireless-regdb systemd-timesyncd tzdata; do
  [[ $(chroot "$ROOT" dpkg-query -W -f='${Status}' "$pkg") == 'install ok installed' ]]
done
echo "Requested user tools verified installed: ${tools[*]} ca-certificates wireless-regdb systemd-timesyncd tzdata"
chroot "$ROOT" apt-get clean
# The DT requests wcnss.mdt. Prefer the verified single ELF over any stock
# split image in the firmware root, without overwriting private files.
fw="$ROOT/usr/lib/firmware"
wcn_sha=8ca8f772198c85be50da4914f11982ff79e43abbcbc79283726d0208dbdc64c1
install -Dm0644 "$fw/qcom/apq8016/wcnss.mbn" "$fw/updates/wcnss.mdt"
echo "$wcn_sha  $fw/updates/wcnss.mdt" | sha256sum -c -
# MSM8916 Venus driver (6.18/7.4) requests this exact path. Acquire only
# through APT's signed Debian package metadata, verify the upstream blob
# (linux-firmware 20250410, VIDEO.VE.1.8-00109), retain its copyright.
venus_rel=qcom/venus-1.8/venus.mbn
venus_sha=f2089a12976b5c798a13742ff5bfea76521f114623c584052426ab0a5dc0870c
test -s "$fw/$venus_rel"
test -s "$ROOT/usr/share/doc/firmware-qcom-soc/copyright"
echo "$venus_sha  $fw/$venus_rel" | sha256sum -c -
# Record provenance and hash in both artifact ZIPs. License is also in rootfs.
{
  printf 'package=firmware-qcom-soc\n'
  printf 'package_version=%s\n' "$(chroot "$ROOT" dpkg-query -W -f='${Version}' firmware-qcom-soc)"
  printf 'source=https://packages.debian.org/trixie/firmware-qcom-soc\n'
  printf 'upstream=https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/tree/qcom/venus-1.8/venus.mbn?h=20250410\n'
  printf 'firmware_version=VIDEO.VE.1.8-00109\n'
  printf 'license=Redistributable; see firmware-qcom-soc.copyright (LICENSE.qcom and qcom/NOTICE.txt upstream)\n'
  printf 'path=/usr/lib/firmware/%s\nsha256=%s\n' "$venus_rel" "$venus_sha"
} > "$OUT/venus-firmware.txt"
cp "$ROOT/usr/share/doc/firmware-qcom-soc/copyright" "$OUT/firmware-qcom-soc.copyright"
# Debian defaults to its own signing key, which mainline cfg80211 does not trust.
# Select the upstream db and its paired signature atomically (slave alternative).
# Manual mode persists across package upgrades; resolve absolute links in chroot.
chroot "$ROOT" /usr/bin/update-alternatives --set regulatory.db /lib/firmware/regulatory.db-upstream
for db in regulatory.db regulatory.db.p7s; do
  target=$(chroot "$ROOT" /usr/bin/readlink -f "/lib/firmware/$db")
  if [[ $target != "/usr/lib/firmware/$db-upstream" ]] || ! chroot "$ROOT" /usr/bin/test -s "$target"; then
    echo "Missing or unexpected wireless-regdb target in rootfs: $db ($target)" >&2
    exit 1
  fi
  printf '%s -> %s\n' "$db" "$target"
done
# Authenticate the actual db against the exact pinned kernel's shipped public
# certificates; never trust a certificate merely because it is in the PKCS#7.
# A future Debian package/key rotation must fail CI rather than disable checking.
openssl cms -verify -binary -inform DER \
  -in "$ROOT/usr/lib/firmware/regulatory.db.p7s-upstream" \
  -content "$ROOT/usr/lib/firmware/regulatory.db-upstream" \
  -nointern -certfile "$KERNEL/regdb-trusted-certs.pem" \
  -CAfile "$KERNEL/regdb-trusted-certs.pem" -no-CApath -no-CAstore -purpose any \
  -out /dev/null
du -sh "$ROOT/usr/lib/firmware/qcom"
# Final installed system uses the user's requested mirror. CI uses the signed
# official archives above to avoid international runner-to-China failures.
: > "$ROOT/etc/apt/sources.list"
cat > "$ROOT/etc/apt/sources.list.d/debian.sources" <<'EOF'
Types: deb
URIs: https://mirrors.aliyun.com/debian/
Suites: trixie trixie-updates
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: https://mirrors.aliyun.com/debian-security/
Suites: trixie-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
printf 'jz03\n' > "$ROOT/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 jz03\n::1 localhost ip6-localhost ip6-loopback\n' > "$ROOT/etc/hosts"
printf 'UUID=%s / ext4 defaults,noatime 0 1\n' "$UUID" > "$ROOT/etc/fstab"
# Ship a real UTC+8 timezone and the lightweight NTP client, not just a label.
test -s "$ROOT/usr/share/zoneinfo/Asia/Shanghai"
ln -sfn /usr/share/zoneinfo/Asia/Shanghai "$ROOT/etc/localtime"
printf 'Asia/Shanghai\n' > "$ROOT/etc/timezone"
install -d "$ROOT/etc/systemd/timesyncd.conf.d"
cat > "$ROOT/etc/systemd/timesyncd.conf.d/90-jz03-aliyun.conf" <<'EOF'
[Time]
NTP=
NTP=ntp.aliyun.com ntp1.aliyun.com ntp2.aliyun.com
FallbackNTP=
FallbackNTP=ntp3.aliyun.com ntp4.aliyun.com ntp5.aliyun.com
EOF
# Enable on the installed filesystem only; do not run NTP on the CI runner.
chroot "$ROOT" systemctl --root=/ enable systemd-timesyncd.service
chroot "$ROOT" systemctl --root=/ is-enabled systemd-timesyncd.service
echo "Timezone and Alibaba Cloud NTP configured: Asia/Shanghai"
mkdir -p "$ROOT/boot" "$ROOT/usr/local/sbin" "$ROOT/etc/initramfs-tools/conf.d" "$ROOT/root/.ssh"
chmod 0700 "$ROOT/root/.ssh"
tar --no-same-owner -xzf "$KERNEL/linux-modules-$REL.tar.gz" -C "$ROOT"
cp "$KERNEL/kernel.config" "$ROOT/boot/config-$REL"
cp "$KERNEL/Image.gz" "$ROOT/boot/vmlinuz-$REL"
cp "$KERNEL/msm8916-jz03.dtb" "$ROOT/boot/"
install -m0755 "$KERNEL/check-device.sh" "$ROOT/usr/local/sbin/check-device"
install -m0755 "$KERNEL/check-cellular.sh" "$ROOT/usr/local/sbin/check-cellular"
printf 'MODULES=list\nCOMPRESS=gzip\n' > "$ROOT/etc/initramfs-tools/conf.d/jz03"
printf 'RESUME=none\n' > "$ROOT/etc/initramfs-tools/conf.d/resume"
# Only the new kernel's modules are staged, and root disk drivers are built in.
chroot "$ROOT" depmod -a "$REL"
bash "$BASE/scripts/configure-debian13.sh" "$ROOT"
# Grow the generated mounted root on first boot; no partition table changes.
install -m0755 "$BASE/scripts/grow-rootfs.sh" "$ROOT/usr/local/sbin/jz03-grow-rootfs"
install -m0644 "$BASE/scripts/jz03-grow-rootfs.service" "$ROOT/etc/systemd/system/jz03-grow-rootfs.service"
printf '%s\n%s\n%s\n' "$LABEL" "$UUID" "$((SIZE*1024*1024))" > "$ROOT/etc/jz03-rootfs-grow.conf"
chroot "$ROOT" /usr/bin/systemctl --root=/ enable jz03-grow-rootfs.service
chroot "$ROOT" /usr/bin/systemctl --root=/ is-enabled jz03-grow-rootfs.service
# Lock root in the public artifact. Provision a password privately offline or using USB ADB.
chroot "$ROOT" passwd -l root
test -x "$ROOT/usr/lib/android-sdk/platform-tools/adbd"
chroot "$ROOT" /usr/lib/android-sdk/platform-tools/adbd --version
if [[ -n ${SSH_PUBLIC_KEY:-} ]]; then
  printf '%s\n' "$SSH_PUBLIC_KEY" > "$ROOT/root/.ssh/authorized_keys"
  ssh-keygen -l -f "$ROOT/root/.ssh/authorized_keys" >/dev/null
  chmod 0600 "$ROOT/root/.ssh/authorized_keys"
fi
# Generate a genuinely matching initramfs; no stale modules from host or 5.15.
chroot "$ROOT" env DEBIAN_FRONTEND=noninteractive mkinitramfs -c gzip -o "/boot/initrd.img-$REL" "$REL"
test -s "$ROOT/boot/initrd.img-$REL"
cp "$ROOT/boot/initrd.img-$REL" "$OUT/initrd.img"
python3 "$BASE/scripts/make-debian-boot.py" "$KERNEL/Image.gz-dtb" "$OUT/initrd.img" "$UUID" "$OUT/boot-direct.img" --direct-root "$LABEL" --boot-mib "$BOOT_MIB"
python3 "$BASE/scripts/make-debian-boot.py" "$KERNEL/Image.gz-dtb" "$OUT/initrd.img" "$UUID" "$OUT/boot.img" --boot-mib "$BOOT_MIB"
# Standalone read-only early boot probe: no rootfs or USB services required.
bash "$BASE/scripts/build-boot-probe.sh" "$OUT/probe-initrd.img"
python3 "$BASE/scripts/make-debian-boot.py" "$KERNEL/Image.gz-dtb" "$OUT/probe-initrd.img" "$UUID" "$OUT/boot-probe.img" --probe --boot-mib "$BOOT_MIB"
# Physical USB serial rescue, tested on b8: read-only rootfs inspection.
bash "$BASE/scripts/build-boot-rescue.sh" "$OUT/rescue-initrd.img" "$UUID" "$LABEL"
python3 "$BASE/scripts/make-debian-boot.py" "$KERNEL/Image.gz-dtb" "$OUT/rescue-initrd.img" "$UUID" "$OUT/boot-usb-rescue.img" --probe --boot-mib "$BOOT_MIB"
# Actual installed packages, including dependencies, from the staged rootfs.
# Installed-Size is Debian package metadata (KiB), not disk usage after dpkg
# path-exclusions. Keep legacy two-column inventory for existing tools.
chroot "$ROOT" dpkg-query -W -f='${Package}\t${Version}\n' > "$OUT/packages.tsv"
{
  printf 'package\tarchitecture\tversion\tinstalled_size_kib\n'
  chroot "$ROOT" dpkg-query -W -f='${db:Status-Abbrev}\t${binary:Package}\t${Architecture}\t${Version}\t${Installed-Size}\n' |
    awk -F '\t' 'BEGIN {OFS="\t"} $1 ~ /^ii/ {print $2,$3,$4,$5}' | LC_ALL=C sort
} > "$OUT/packages-installed.tsv"
chroot "$ROOT" apt-mark showmanual | LC_ALL=C sort -u > "$OUT/packages-manual.txt"
cp "$KERNEL"/{kernel-release.txt,build-info.txt,kernel.config,regdb-trusted-certs.pem,msm8916-jz03.dtb,Image.gz-dtb} "$OUT/"
cp "$BASE/DEBIAN13.md" "$OUT/"
cp "$BASE/scripts/inject-ssh-key.sh" "$BASE/scripts/set-root-password.sh" "$BASE/scripts/make-debian-boot.py" "$BASE/scripts/inject-firmware.sh" "$BASE/scripts/ext4-to-sparse.py" "$OUT/"
printf 'rootfs_uuid=%s\nrootfs_bytes=%s\nrootfs_partition_label=%s\nboot_partition_max_bytes=%s\nkernel=%s\n' "$UUID" "$((SIZE*1024*1024))" "$LABEL" "$((BOOT_MIB*1024*1024))" "$REL" > "$OUT/image-info.txt"
# Never ship cloned machine identity, host keys, resolver state or CI metadata.
rm -f "$ROOT/usr/sbin/policy-rc.d" "$ROOT/etc/ssh/ssh_host_"* "$ROOT/var/lib/dbus/machine-id" "$ROOT/var/lib/systemd/random-seed"
: > "$ROOT/etc/machine-id"
ln -s /etc/machine-id "$ROOT/var/lib/dbus/machine-id"
rm -f "$ROOT/etc/resolv.conf"
ln -s /run/NetworkManager/resolv.conf "$ROOT/etc/resolv.conf"
rm -rf "$ROOT/var/lib/apt/lists/"* "$ROOT/var/cache/apt/archives/"*.deb "$ROOT/var/log/"*.log "$ROOT/tmp/"*
for m in dev/pts dev sys proc; do umount "$ROOT/$m"; done
du -sh "$ROOT"
IMG="$OUT/rootfs.ext4.img"
truncate -s "${SIZE}M" "$IMG"
mkfs.ext4 -F -b 4096 -E lazy_itable_init=0,lazy_journal_init=0 -m 1 -L jz03-rootfs -U "$UUID" -d "$ROOT" "$IMG"
e2fsck -fn "$IMG"
# Report actual allocated and free blocks, including ext4 metadata, so
# changes in image payload can be compared independently of fixed raw capacity.
read -r blocks free blocksize < <(LC_ALL=C dumpe2fs -h "$IMG" 2>/dev/null | awk '
  /^Block count:/ {b=$3}
  /^Free blocks:/ {f=$3}
  /^Block size:/ {s=$3}
  END {if (b && s && f >= 0) print b, f, s; else exit 1}')
[[ $blocks =~ ^[0-9]+$ && $free =~ ^[0-9]+$ && $blocksize =~ ^[0-9]+$ ]] && (( blocks >= free && blocksize > 0 ))
printf 'rootfs_allocated_bytes=%s\nrootfs_free_bytes=%s\n' "$(((blocks-free)*blocksize))" "$((free*blocksize))" | tee -a "$OUT/image-info.txt"
test "$(blkid -p -s UUID -o value "$IMG")" = "$UUID"
debugfs -R "stat /boot/initrd.img-$REL" "$IMG"
debugfs -R "cat /etc/apt/sources.list.d/debian.sources" "$IMG" | grep -q 'mirrors.aliyun.com'
debugfs -R "stat /sbin/init" "$IMG"
# Verify the requested tools are also recorded as installed in the delivered image.
debugfs -R "dump /var/lib/dpkg/status $ROOT/image-dpkg-status" "$IMG"
for pkg in "${tools[@]}" ca-certificates wireless-regdb systemd-timesyncd tzdata; do
  awk -v name="$pkg" 'BEGIN {RS=""; FS="\n"} {p=0; ok=0; for (i=1;i<=NF;i++) {if ($i == "Package: " name) p=1; if ($i == "Status: install ok installed") ok=1} if (p && ok) found=1} END {exit !found}' "$ROOT/image-dpkg-status"
done
rm -f "$ROOT/image-dpkg-status"
echo "Requested user tools verified in final rootfs"
# Check the delivered timezone, service enable link and NTP sources.
debugfs -R "cat /etc/timezone" "$IMG" | grep -Fxq 'Asia/Shanghai'
debugfs -R "stat /etc/localtime" "$IMG" | grep -Fq 'Fast link dest: "/usr/share/zoneinfo/Asia/Shanghai"'
debugfs -R "stat /etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service" "$IMG" | grep -Fq 'systemd-timesyncd.service'
ntp_config=$(debugfs -R "cat /etc/systemd/timesyncd.conf.d/90-jz03-aliyun.conf" "$IMG")
for line in '[Time]' 'NTP=' 'NTP=ntp.aliyun.com ntp1.aliyun.com ntp2.aliyun.com' 'FallbackNTP=' 'FallbackNTP=ntp3.aliyun.com ntp4.aliyun.com ntp5.aliyun.com'; do
  grep -Fxq "$line" <<< "$ntp_config"
done
echo "Timezone and Alibaba Cloud NTP verified in rootfs: Asia/Shanghai, systemd-timesyncd enabled"
# Confirm all three USB management settings in the delivered filesystem.
debugfs -R "cat /etc/NetworkManager/system-connections/jz03-usb.nmconnection" "$IMG" | grep -Fxq 'address1=192.168.68.1/24'
debugfs -R "cat /etc/jz03-debug.nft" "$IMG" | grep -Fxq '    iifname != "usb0" ip daddr 192.168.68.1 tcp dport 22 drop'
debugfs -R "cat /etc/ssh/sshd_config" "$IMG" | grep -Fxq 'Match User root Address 192.168.68.0/24 LocalAddress 192.168.68.1'
echo "USB management defaults verified in rootfs: 192.168.68.1/24"
# Confirm the final ext4 contains the generated WPA2/CCMP Wi-Fi access point.
hotspot=$(debugfs -R "cat /etc/NetworkManager/system-connections/jz03-hotspot.nmconnection" "$IMG")
for line in 'id=jz03-hotspot' 'autoconnect-priority=-10' 'ssid=JZ03' 'mode=ap' 'band=bg' 'channel=6' 'method=shared' 'address1=10.77.0.1/24' 'method=disabled' '[wifi-security]' 'key-mgmt=wpa-psk' 'proto=rsn;' 'pairwise=ccmp;' 'group=ccmp;' 'psk=JZ038916'; do
  grep -Fxq "$line" <<< "$hotspot"
done
# NetworkManager may omit autoconnect=true (its default); reject false.
if grep -Fxq 'autoconnect=false' <<< "$hotspot"; then
  echo "Expected auto-start WPA2 Wi-Fi access point" >&2
  exit 1
fi
debugfs -R "stat /etc/NetworkManager/system-connections/jz03-hotspot.nmconnection" "$IMG" | grep -Eq 'Mode:[[:space:]]+0600'
echo "Wi-Fi hotspot defaults verified in rootfs: JZ03 (WPA2-PSK/CCMP), 10.77.0.1/24"
# Verify the exact firmware bytes actually stored in the final ext4.
debugfs -R "dump -p /usr/lib/firmware/$venus_rel $ROOT/venus-image-check.mbn" "$IMG"
echo "$venus_sha  $ROOT/venus-image-check.mbn" | sha256sum -c -
rm -f "$ROOT/venus-image-check.mbn"
# Android sparse is directly usable with fastboot, while the raw compressed copy
# is retained for Linux/WSL, password injection and recovery tools.
python3 "$BASE/scripts/ext4-to-sparse.py" "$IMG" "$OUT/rootfs.sparse.img"
simg2img "$OUT/rootfs.sparse.img" "$ROOT/roundtrip.ext4"
e2fsck -fn "$ROOT/roundtrip.ext4"
python3 "$BASE/scripts/ext4-to-sparse.py" "$IMG" "$OUT/rootfs.sparse.img" --verify "$ROOT/roundtrip.ext4"
# Verify the image even when DONT_CARE leaves nonzero stale free blocks on eMMC.
e2fsck -fn "$ROOT/roundtrip.ext4"
rm "$ROOT/roundtrip.ext4"
zstd -T0 -10 --rm "$IMG"
(cd "$OUT"; find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
echo "Debian 13 ARM64 4G image built and filesystem verified. Hardware not tested."

