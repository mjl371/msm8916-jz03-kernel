#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Build a JZ03 kernel: KVER selects a supported series or exact release,
# VARIANT selects 4g or nomodem. Both dimensions can be built in one Actions run.
set -euo pipefail
BASE=$(cd "$(dirname "$0")/.." && pwd)
if [[ ${1:-} == --list-kernels ]]; then
  printf '%s\n' 6.18 7.4
  exit 0
fi
KVER=${KVER:-6.18}
VARIANT=${VARIANT:-4g}
BUILD_NUMBER=${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-0}}
case "$VARIANT" in 4g|nomodem) ;; *) echo "Expected 4g or nomodem" >&2; exit 2 ;; esac
[[ $BUILD_NUMBER =~ ^[0-9]+$ ]] || { echo "Invalid build number" >&2; exit 2; }

# Resolve once before a matrix build and verify the fetched tag's commit.
REQUESTED_KVER=$KVER
if [[ -n ${RESOLVED_COMMIT:-} ]]; then
  [[ $RESOLVED_COMMIT =~ ^[0-9a-f]{40}$ && $KVER =~ ^(6\.18|7\.4)(\.[1-9][0-9]*)?$ ]] || { echo "Invalid resolved version/commit" >&2; exit 2; }
  [[ ${RESOLVED_REPO:-} == https://github.com/gregkh/linux.git || ${RESOLVED_REPO:-} == https://github.com/torvalds/linux.git ]] || { echo "Invalid resolved source" >&2; exit 2; }
  SERIES=${KVER%.*}
  case "$KVER" in 6.18|7.4) SERIES=$KVER ;; esac
  KREPO=$RESOLVED_REPO
  EXPECTED=$RESOLVED_COMMIT
else
  resolution=$(python3 "$BASE/scripts/resolve-kernel.py" --lines -- "$KVER")
  mapfile -t resolved <<< "$resolution"
  [[ ${#resolved[@]} == 4 ]]
  SERIES=${resolved[0]}
  KVER=${resolved[1]}
  KREPO=${resolved[2]}
  EXPECTED=${resolved[3]}
fi
echo "Building $KVER ($SERIES) at $EXPECTED from $KREPO"

case "$SERIES" in
  6.18)
    KVER_OVERLAY=""
    RENAME_CARVEOUTS=0
    ;;
  7.4)
    KVER_OVERLAY="$BASE/dts/jz03-7.4.dtsi"
    RENAME_CARVEOUTS=1
    ;;
  *) echo "Unsupported series=$SERIES (expected: $(bash "$0" --list-kernels | tr '\n' ' '))" >&2; exit 2 ;;
esac

suffix="-jz03-$VARIANT-b$BUILD_NUMBER"
# An explicitly empty LOCALVERSION suppresses the SCM suffix with AUTO off.
export LOCALVERSION=""
WORK=${WORK_DIR:-"$BASE/.build"}/$KVER/$VARIANT
DIST=${DIST_DIR:-"$BASE/dist/$KVER-$VARIANT"}
SRC="$WORK/linux-$KVER"
OBJ="$WORK/obj"
STAGE="$WORK/stage-b$BUILD_NUMBER"
export ARCH=arm64 CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}
export KBUILD_BUILD_USER=jz03-builder KBUILD_BUILD_HOST=ci
mkdir -p "$WORK" "$DIST"
if [[ -n $(find "$DIST" -mindepth 1 -print -quit) ]]; then
  echo "Use an empty DIST_DIR to avoid mixing releases: $DIST" >&2
  exit 1
fi
if [[ ! -d "$SRC/.git" ]]; then
  git clone --depth=1 --single-branch --branch "v$KVER" "$KREPO" "$SRC"
fi
test "$(git -C "$SRC" rev-parse HEAD)" = "$EXPECTED" || {
  echo "Source checkout does not match expected upstream commit $EXPECTED; use a fresh WORK_DIR" >&2
  exit 1
}
test "$(git -C "$SRC" rev-parse "v$KVER^{commit}")" = "$EXPECTED"
export KBUILD_BUILD_TIMESTAMP="$(git -C "$SRC" show -s --format=%cI HEAD)"
# Context-checked WCN3620 Wi-Fi stability candidates.
bash "$BASE/scripts/apply-wcn36xx.sh" "$SRC"
wifi_patch="$BASE/scripts/patches/wcn36xx-jz03-stability.patch"
# Verify the upstream delay before building: equivalent to OpenXPlay 5.15 fix 5d44ab9e2042.
grep -F 'usleep_range(1000, 10000);' "$SRC/drivers/bluetooth/btqcomsmd.c"
soc="$SRC/arch/arm64/boot/dts/qcom/msm8916.dtsi"
if [[ $RENAME_CARVEOUTS == 1 ]]; then
  # Only this board DTB is built. Name the fixed carveouts like the original
  # boot DTB so old bootloaders which match node paths see the expected names.
  sed -i 's/wcnss_mem: wcnss {/wcnss_mem: wcnss@8df00000 {/; s/venus_mem: venus {/venus_mem: venus@8e500000 {/; s/mba_mem: mba {/mba_mem: mba@8ea00000 {/' "$soc"
  grep -F 'mba_mem: mba@8ea00000 {' "$soc"
fi
# LK1ST drops remoteproc@* nodes with an mpss child and their reservations.
# Preserve the mpss label, driver binding and address. Only build the JZ03 DTB.
sed -i 's/mpss: remoteproc@4080000 {/mpss: modem@4080000 {/' "$soc"
grep -F 'mpss: modem@4080000 {' "$soc"
board="$SRC/arch/arm64/boot/dts/qcom/msm8916-jz03.dts"
cp "$BASE/dts/msm8916-jz03.dts" "$board"
if [[ -n $KVER_OVERLAY ]]; then
  cat "$KVER_OVERLAY" >> "$board"
fi
if [[ $VARIANT == nomodem ]]; then
  cat "$BASE/dts/jz03-nomodem.dtsi" >> "$board"
fi
grep -q 'msm8916-jz03.dtb' "$SRC/arch/arm64/boot/dts/qcom/Makefile" ||
  printf '\ndtb-$(CONFIG_ARCH_QCOM) += msm8916-jz03.dtb\n' >> "$SRC/arch/arm64/boot/dts/qcom/Makefile"
mkdir -p "$OBJ" "$STAGE"
cp "$BASE/configs/msm8916-base.config" "$OBJ/.config"
cd "$SRC"
scripts/kconfig/merge_config.sh -m -O "$OBJ" "$OBJ/.config" "$BASE/configs/jz03-extra.config"
scripts/config --file "$OBJ/.config" --set-str LOCALVERSION "$suffix" --disable LOCALVERSION_AUTO
make O="$OBJ" olddefconfig
cp "$OBJ/.config" "$DIST/kernel.config"
# Prevent silently green builds which have lost the key requested capabilities.
must() {
    if ! grep -qxF "CONFIG_$1=$2" "$OBJ/.config"; then
      echo "::error::Required CONFIG_$1=$2 missing after olddefconfig"
      grep -E "^(CONFIG_$1=|# CONFIG_$1 )" "$OBJ/.config" || true
      return 1
    fi
}
for x in EXTCON_USB_GPIO USB_CHIPIDEA_MSM PHY_QCOM_USB_HS LEDS_GPIO INPUT_UINPUT BLK_DEV_INITRD RD_GZIP MODULES MODULE_UNLOAD ARCH_QCOM IKCONFIG_PROC DEVTMPFS DEVTMPFS_MOUNT MMC MMC_BLOCK MMC_SDHCI_MSM EXT4_FS EFI_PARTITION USB_GADGET USB_CHIPIDEA_UDC USB_CONFIGFS_RNDIS USB_CONFIGFS_ECM USB_CONFIGFS_NCM USB_CONFIGFS_MASS_STORAGE USB_CONFIGFS_F_FS USB_CONFIGFS_ACM NETFILTER_ADVANCED NF_TABLES NF_TABLES_INET NF_TABLES_IPV4 NF_TABLES_IPV6 NETFILTER_NETLINK NF_NAT_MASQUERADE QCOM_RMTFS_MEM QCOM_SMEM QRTR QRTR_SMD RPMSG_CHAR RPMSG_CTRL RPMSG_QCOM_SMD BT_BREDR BT_LE BT_RFCOMM_TTY; do must "$x" y; done
for x in BT BT_QCOMSMD BT_RFCOMM WCN36XX QCOM_WCNSS_PIL QCOM_WCNSS_CTRL QCOM_BAM_DMUX QCOM_Q6V5_MSS RPMSG_WWAN_CTRL USB_CONFIGFS VIDEO_QCOM_VENUS NF_CONNTRACK NF_NAT NFT_CT NFT_NAT NFT_MASQ NFT_REJECT NFT_REJECT_IPV4 NFT_REJECT_IPV6 NFT_REJECT_INET NF_REJECT_IPV4 NF_REJECT_IPV6 NF_CONNTRACK_FTP NF_CONNTRACK_IRC NF_CONNTRACK_SIP NF_CONNTRACK_TFTP NF_CONNTRACK_PPTP NF_CONNTRACK_H323 NF_NAT_FTP NF_NAT_IRC NF_NAT_SIP NF_NAT_TFTP NF_NAT_PPTP NF_NAT_H323; do must "$x" m; done
# Require signed regdb with precisely the upstream kernel's shipped trust anchors.
must CFG80211 m
must CFG80211_REQUIRE_SIGNED_REGDB y
must CFG80211_USE_KERNEL_REGDB_KEYS y
# Hidden string Kconfig may be omitted entirely; reject any nonempty extra key directory.
if grep -qE '^CONFIG_CFG80211_EXTRA_REGDB_KEYDIR="[^"]' "$OBJ/.config"; then
  echo "Unexpected extra regulatory trust anchors" >&2
  exit 1
fi
# Export the same public X.509 certificates that cfg80211's Makefile embeds.
# Include this bundle in SHA256SUMS so the image builder can reject mismatched dbs.
python3 - "$SRC/net/wireless/certs" > "$DIST/regdb-trusted-certs.pem" <<'PY'
import pathlib, re, subprocess, sys
certs = sorted(pathlib.Path(sys.argv[1]).glob("*.hex"))
if not certs:
    raise SystemExit("No upstream regulatory certificates in kernel source")
for cert in certs:
    source = re.sub(r"/\*.*?\*/", "", cert.read_text(), flags=re.S)
    der = bytes(int(token, 16) for token in re.findall(r"0x([0-9a-fA-F]{2})\b", source))
    subprocess.run(["openssl", "x509", "-inform", "DER", "-outform", "PEM"],
                   input=der, check=True)
PY
test -s "$DIST/regdb-trusted-certs.pem"
make O="$OBJ" -j"${JOBS:-$(nproc)}" Image Image.gz qcom/msm8916-jz03.dtb modules
release=$(make -s O="$OBJ" kernelrelease)
expected=$KVER
if [[ $expected == *.* && $expected != *.*.* ]]; then expected+=.0; fi
[[ $release == "$expected$suffix" ]] || { echo "Unexpected kernel release: $release" >&2; exit 1; }
make O="$OBJ" INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 modules_install
rm -f "$STAGE/lib/modules/$release/build" "$STAGE/lib/modules/$release/source"
depmod -b "$STAGE" "$release"
# Driver output check: no promise of working hardware until the actual device is tested.
for mod in usb_f_fs libcomposite btqcomsmd rfcomm wcn36xx usb_f_mass_storage usb_f_rndis qcom_q6v5_mss qcom_bam_dmux rpmsg_wwan_ctrl nf_conntrack nf_nat nft_ct nft_nat nft_masq nft_reject nft_reject_ipv4 nft_reject_ipv6 nft_reject_inet nf_reject_ipv4 nf_reject_ipv6 nf_conntrack_ftp nf_conntrack_irc nf_conntrack_sip nf_conntrack_tftp nf_conntrack_pptp nf_conntrack_h323 nf_nat_ftp nf_nat_irc nf_nat_sip nf_nat_tftp nf_nat_pptp nf_nat_h323; do
  find "$STAGE/lib/modules/$release" -name "$mod.ko*" | grep -q .
done
# Confirm the packaged driver has the independent load-time A/B controls.
wifi_module=$(find "$STAGE/lib/modules/$release" -name 'wcn36xx.ko*' -print -quit)
test -n "$wifi_module"
modinfo -F parm "$wifi_module" > "$DIST/wcn36xx-parameters.txt"
for param in wcn3620_disable_ps wcn3620_stability_cfg wcn3620_sw_ap_gtk; do
  grep -qE "^$param:" "$DIST/wcn36xx-parameters.txt"
done
echo "Verified WCN3620 Wi-Fi stability parameters in packaged wcn36xx module"
cp "$OBJ/arch/arm64/boot/Image" "$DIST/Image"
cp "$OBJ/arch/arm64/boot/Image.gz" "$DIST/Image.gz"
cp "$OBJ/arch/arm64/boot/dts/qcom/msm8916-jz03.dtb" "$DIST/"
bash "$BASE/scripts/verify-board.sh" "$DIST/msm8916-jz03.dtb" "$VARIANT"
cp "$BASE/scripts/setup-debian.sh" "$DIST/"
cat "$DIST/Image.gz" "$DIST/msm8916-jz03.dtb" > "$DIST/Image.gz-dtb"
dtc -I dtb -O dts "$DIST/msm8916-jz03.dtb" > "$DIST/msm8916-jz03.compiled.dts"
tar -C "$STAGE" -czf "$DIST/linux-modules-$release.tar.gz" "lib/modules/$release"
printf '%s\n' "$release" > "$DIST/kernel-release.txt"
{
  echo "requested_kernel=$REQUESTED_KVER"
  echo "kernel_series=$SERIES"
  echo "kernel_version=$KVER"
  echo "source=${KREPO%.git}/tree/$EXPECTED"
  echo "build_config_source=https://github.com/msm8916-mainline/linux/blob/ea3a5c52f8f62f6464b6cdc06b700f0704f1c04a/arch/arm64/configs/msm8916_defconfig"
  echo "builder_commit=$(git -C "$BASE" rev-parse HEAD)"
  echo "kernelrelease=$release"
  echo "variant=$VARIANT"
  echo "wifi_stability_patch_sha256=$(sha256sum "$wifi_patch" | cut -d' ' -f1)"
  echo "wifi_stability_status=compile-tested candidate; JZ03 hardware validation required"
  echo "build_number=$BUILD_NUMBER"
  echo "run_attempt=${GITHUB_RUN_ATTEMPT:-1}"
  echo "built_at_utc=$(date -u +%FT%TZ)"
  "${CROSS_COMPILE}gcc" --version
  echo "board_status=EXPERIMENTAL; compile-only, not boot tested"
} > "$DIST/build-info.txt"
cp "$BASE/BUILD.md" "$DIST/"
cp "$BASE/scripts/repack-boot.py" "$DIST/"
cp "$BASE/scripts/check-device.sh" "$DIST/"
cp "$BASE/scripts/check-cellular.sh" "$DIST/"
mkdir -p "$DIST/source-overlays"
cp -r "$BASE/configs" "$BASE/dts" "$BASE/scripts" "$DIST/source-overlays/"
cp "$SRC/COPYING" "$DIST/source-overlays/LINUX-COPYING"
# Full corresponding source: upstream fixed git commit plus source-overlays/build script.
(cd "$DIST"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
  printf '### JZ03 kernel build\n- Release: %s\n- Upstream tag: v%s\n- Commit: %s\n- Source: %s\n' "$release" "$KVER" "$EXPECTED" "$KREPO" >> "$GITHUB_STEP_SUMMARY"
fi
echo "Built $release; artifacts in $DIST"
