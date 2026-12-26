#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Native arm64 build; never touches device block partitions.
set -euo pipefail
[[ $EUID == 0 && $(uname -m) == aarch64 ]] || { echo "Run as root on native arm64 Linux"; exit 2; }
BASE=$(cd "$(dirname "$0")/.." && pwd)
KERNEL=$(realpath "$1")
OUT=$(realpath -m "$2")
SIZE=${ROOTFS_MIB:-1536}
[[ $SIZE =~ ^[0-9]+$ ]] && (( SIZE >= 768 && SIZE <= 8192 )) || { echo "ROOTFS_MIB must be 768..8192"; exit 2; }
mkdir -p "$OUT"
[[ -z $(find "$OUT" -mindepth 1 -print -quit) ]] || { echo "Output must be empty"; exit 2; }
(cd "$KERNEL"; sha256sum -c SHA256SUMS)
REL=$(cat "$KERNEL/kernel-release.txt")
[[ $REL =~ ^[0-9]+\.[0-9]+\.[0-9]+-jz03-4g-b[0-9]+$ ]] || { echo "Expected current JZ03 4G kernel"; exit 2; }
for opt in BLK_DEV_INITRD RD_GZIP MMC MMC_BLOCK MMC_SDHCI_MSM EXT4_FS EFI_PARTITION DEVTMPFS USB_GADGET; do
  grep -qx "CONFIG_$opt=y" "$KERNEL/kernel.config"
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
chroot "$ROOT" apt-get update
chroot "$ROOT" env DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
  systemd-sysv udev dbus kmod initramfs-tools e2fsprogs dosfstools ca-certificates \
  openssh-server iproute2 iputils-ping network-manager dnsmasq-base nftables \
  bluez iw wpasupplicant rfkill modemmanager libqmi-utils qrtr-tools rmtfs adbd \
  firmware-qcom-soc usbutils evtest v4l-utils curl sudo
chroot "$ROOT" apt-get clean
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
ln -sf /usr/share/zoneinfo/Asia/Shanghai "$ROOT/etc/localtime"
printf 'Asia/Shanghai\n' > "$ROOT/etc/timezone"
mkdir -p "$ROOT/boot" "$ROOT/usr/local/sbin" "$ROOT/etc/initramfs-tools/conf.d" "$ROOT/root/.ssh"
chmod 0700 "$ROOT/root/.ssh"
tar --no-same-owner -xzf "$KERNEL/linux-modules-$REL.tar.gz" -C "$ROOT"
cp "$KERNEL/kernel.config" "$ROOT/boot/config-$REL"
cp "$KERNEL/Image.gz" "$ROOT/boot/vmlinuz-$REL"
cp "$KERNEL/msm8916-jz03-v20.dtb" "$ROOT/boot/"
install -m0755 "$KERNEL/check-device.sh" "$ROOT/usr/local/sbin/check-device"
install -m0755 "$KERNEL/check-cellular.sh" "$ROOT/usr/local/sbin/check-cellular"
printf 'MODULES=most\nCOMPRESS=gzip\n' > "$ROOT/etc/initramfs-tools/conf.d/jz03"
printf 'RESUME=none\n' > "$ROOT/etc/initramfs-tools/conf.d/resume"
# Only the new kernel's modules are staged, and root disk drivers are built in.
chroot "$ROOT" depmod -a "$REL"
bash "$BASE/scripts/configure-debian13.sh" "$ROOT"
# Optional lab root password hash supplied via a protected Actions secret.
# Never put passwords or password hashes into repository code or logs.
if [[ -n ${ROOT_PASSWORD_HASH:-} ]]; then
  [[ $ROOT_PASSWORD_HASH == '$6
if [[ -n ${SSH_PUBLIC_KEY:-} ]]; then
  printf '%s\n' "$SSH_PUBLIC_KEY" > "$ROOT/root/.ssh/authorized_keys"
  ssh-keygen -l -f "$ROOT/root/.ssh/authorized_keys" >/dev/null
  chmod 0600 "$ROOT/root/.ssh/authorized_keys"
fi
# Generate a genuinely matching initramfs; no stale modules from host or 5.15.
chroot "$ROOT" env DEBIAN_FRONTEND=noninteractive mkinitramfs -c gzip -o "/boot/initrd.img-$REL" "$REL"
test -s "$ROOT/boot/initrd.img-$REL"
cp "$ROOT/boot/initrd.img-$REL" "$OUT/initrd.img"
python3 "$BASE/scripts/make-debian-boot.py" "$KERNEL/Image.gz-dtb" "$OUT/initrd.img" "$UUID" "$OUT/boot.img"
chroot "$ROOT" dpkg-query -W -f='${Package}\t${Version}\n' > "$OUT/packages.tsv"
cp "$KERNEL"/{kernel-release.txt,build-info.txt,kernel.config,msm8916-jz03-v20.dtb,Image.gz-dtb} "$OUT/"
cp "$BASE/DEBIAN13.md" "$OUT/"
cp "$BASE/scripts/inject-ssh-key.sh" "$OUT/"
printf 'rootfs_uuid=%s\nrootfs_bytes=%s\nkernel=%s\n' "$UUID" "$((SIZE*1024*1024))" "$REL" > "$OUT/image-info.txt"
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
mkfs.ext4 -F -m 1 -L jz03-rootfs -U "$UUID" -d "$ROOT" "$IMG"
e2fsck -fn "$IMG"
test "$(blkid -p -s UUID -o value "$IMG")" = "$UUID"
debugfs -R "stat /boot/initrd.img-$REL" "$IMG"
debugfs -R "cat /etc/apt/sources.list.d/debian.sources" "$IMG" | grep -q 'mirrors.aliyun.com'
zstd -T0 -10 --rm "$IMG"
(cd "$OUT"; find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
echo "Debian 13 ARM64 4G image built and filesystem verified. Hardware not tested."
* && $ROOT_PASSWORD_HASH != *
if [[ -n ${SSH_PUBLIC_KEY:-} ]]; then
  printf '%s\n' "$SSH_PUBLIC_KEY" > "$ROOT/root/.ssh/authorized_keys"
  ssh-keygen -l -f "$ROOT/root/.ssh/authorized_keys" >/dev/null
  chmod 0600 "$ROOT/root/.ssh/authorized_keys"
fi
# Generate a genuinely matching initramfs; no stale modules from host or 5.15.
chroot "$ROOT" env DEBIAN_FRONTEND=noninteractive mkinitramfs -c gzip -o "/boot/initrd.img-$REL" "$REL"
test -s "$ROOT/boot/initrd.img-$REL"
cp "$ROOT/boot/initrd.img-$REL" "$OUT/initrd.img"
python3 "$BASE/scripts/make-debian-boot.py" "$KERNEL/Image.gz-dtb" "$OUT/initrd.img" "$UUID" "$OUT/boot.img"
chroot "$ROOT" dpkg-query -W -f='${Package}\t${Version}\n' > "$OUT/packages.tsv"
cp "$KERNEL"/{kernel-release.txt,build-info.txt,kernel.config,msm8916-jz03-v20.dtb,Image.gz-dtb} "$OUT/"
cp "$BASE/DEBIAN13.md" "$OUT/"
cp "$BASE/scripts/inject-ssh-key.sh" "$OUT/"
printf 'rootfs_uuid=%s\nrootfs_bytes=%s\nkernel=%s\n' "$UUID" "$((SIZE*1024*1024))" "$REL" > "$OUT/image-info.txt"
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
mkfs.ext4 -F -m 1 -L jz03-rootfs -U "$UUID" -d "$ROOT" "$IMG"
e2fsck -fn "$IMG"
test "$(blkid -p -s UUID -o value "$IMG")" = "$UUID"
debugfs -R "stat /boot/initrd.img-$REL" "$IMG"
debugfs -R "cat /etc/apt/sources.list.d/debian.sources" "$IMG" | grep -q 'mirrors.aliyun.com'
zstd -T0 -10 --rm "$IMG"
(cd "$OUT"; find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
echo "Debian 13 ARM64 4G image built and filesystem verified. Hardware not tested."
\n'* && $ROOT_PASSWORD_HASH != *:* ]] || { echo 'Expected a SHA-512 crypt hash'; exit 2; }
  printf 'root:%s\n' "$ROOT_PASSWORD_HASH" | chroot "$ROOT" chpasswd -e
else
  chroot "$ROOT" passwd -l root
fi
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
python3 "$BASE/scripts/make-debian-boot.py" "$KERNEL/Image.gz-dtb" "$OUT/initrd.img" "$UUID" "$OUT/boot.img"
chroot "$ROOT" dpkg-query -W -f='${Package}\t${Version}\n' > "$OUT/packages.tsv"
cp "$KERNEL"/{kernel-release.txt,build-info.txt,kernel.config,msm8916-jz03-v20.dtb,Image.gz-dtb} "$OUT/"
cp "$BASE/DEBIAN13.md" "$OUT/"
cp "$BASE/scripts/inject-ssh-key.sh" "$OUT/"
printf 'rootfs_uuid=%s\nrootfs_bytes=%s\nkernel=%s\n' "$UUID" "$((SIZE*1024*1024))" "$REL" > "$OUT/image-info.txt"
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
mkfs.ext4 -F -m 1 -L jz03-rootfs -U "$UUID" -d "$ROOT" "$IMG"
e2fsck -fn "$IMG"
test "$(blkid -p -s UUID -o value "$IMG")" = "$UUID"
debugfs -R "stat /boot/initrd.img-$REL" "$IMG"
debugfs -R "cat /etc/apt/sources.list.d/debian.sources" "$IMG" | grep -q 'mirrors.aliyun.com'
zstd -T0 -10 --rm "$IMG"
(cd "$OUT"; find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
echo "Debian 13 ARM64 4G image built and filesystem verified. Hardware not tested."
