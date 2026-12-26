#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
BASE=$(cd "$(dirname "$0")/.." && pwd)
KVER=7.4
EXPECTED=87b69755cfd30f028f8f8822a7f1ea88036f7d88
WORK=${WORK_DIR:-"$BASE/.build"}
DIST=${DIST_DIR:-"$BASE/dist"}
SRC="$WORK/linux-$KVER"
OBJ="$WORK/obj"
STAGE="$WORK/stage"
export ARCH=arm64 CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}
export KBUILD_BUILD_USER=jz03-builder KBUILD_BUILD_HOST=ci
mkdir -p "$WORK" "$DIST"
if [[ ! -d "$SRC/.git" ]]; then
  git clone --depth=1 --single-branch --branch "v$KVER" https://github.com/torvalds/linux.git "$SRC"
fi
test "$(git -C "$SRC" rev-parse HEAD)" = "$EXPECTED"
export KBUILD_BUILD_TIMESTAMP="$(git -C "$SRC" show -s --format=%cI HEAD)"
# Verify the upstream delay before building: equivalent to OpenXPlay 5.15 fix 5d44ab9e2042.
grep -F 'usleep_range(1000, 10000);' "$SRC/drivers/bluetooth/btqcomsmd.c"
# Only this board DTB is built. Name the fixed carveouts like the original
# boot DTB so old bootloaders which match node paths see the expected names.
sed -i 's/wcnss_mem: wcnss {/wcnss_mem: wcnss@8df00000 {/; s/venus_mem: venus {/venus_mem: venus@8e500000 {/; s/mba_mem: mba {/mba_mem: mba@8ea00000 {/' "$SRC/arch/arm64/boot/dts/qcom/msm8916.dtsi"
grep -F 'mba_mem: mba@8ea00000 {' "$SRC/arch/arm64/boot/dts/qcom/msm8916.dtsi"
# LK1ST drops remoteproc@* nodes with an mpss child and their reservations.
# Preserve the mpss label, driver binding and address. Only build the JZ03 DTB.
soc="$SRC/arch/arm64/boot/dts/qcom/msm8916.dtsi"
sed -i 's/mpss: remoteproc@4080000 {/mpss: modem@4080000 {/' "$soc"
grep -F 'mpss: modem@4080000 {' "$soc"
cp "$BASE/dts/msm8916-jz03-v20.dts" "$SRC/arch/arm64/boot/dts/qcom/"
grep -q 'msm8916-jz03-v20.dtb' "$SRC/arch/arm64/boot/dts/qcom/Makefile" ||
  printf '\ndtb-$(CONFIG_ARCH_QCOM) += msm8916-jz03-v20.dtb\n' >> "$SRC/arch/arm64/boot/dts/qcom/Makefile"
mkdir -p "$OBJ" "$STAGE"
cp "$BASE/configs/msm8916-base.config" "$OBJ/.config"
cd "$SRC"
scripts/kconfig/merge_config.sh -m -O "$OBJ" "$OBJ/.config" "$BASE/configs/jz03-extra.config"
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
for x in EXTCON_USB_GPIO USB_CHIPIDEA_MSM PHY_QCOM_USB_HS LEDS_GPIO INPUT_UINPUT BLK_DEV_INITRD RD_GZIP MODULES MODULE_UNLOAD ARCH_QCOM IKCONFIG_PROC DEVTMPFS DEVTMPFS_MOUNT MMC MMC_BLOCK MMC_SDHCI_MSM EXT4_FS EFI_PARTITION USB_GADGET USB_CHIPIDEA_UDC USB_CONFIGFS_RNDIS USB_CONFIGFS_ECM USB_CONFIGFS_NCM USB_CONFIGFS_MASS_STORAGE USB_CONFIGFS_F_FS USB_CONFIGFS_ACM QCOM_RMTFS_MEM QCOM_SMEM QRTR QRTR_SMD RPMSG_CHAR RPMSG_CTRL RPMSG_QCOM_SMD BT_BREDR BT_LE BT_RFCOMM_TTY; do must "$x" y; done
for x in BT BT_QCOMSMD BT_RFCOMM WCN36XX QCOM_WCNSS_PIL QCOM_WCNSS_CTRL QCOM_BAM_DMUX QCOM_Q6V5_MSS RPMSG_WWAN_CTRL USB_CONFIGFS VIDEO_QCOM_VENUS; do must "$x" m; done
make O="$OBJ" -j"${JOBS:-$(nproc)}" Image Image.gz qcom/msm8916-jz03-v20.dtb modules
release=$(make -s O="$OBJ" kernelrelease)
make O="$OBJ" INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 modules_install
rm -f "$STAGE/lib/modules/$release/build" "$STAGE/lib/modules/$release/source"
depmod -b "$STAGE" "$release"
# Driver output check: no promise of working hardware until the actual device is tested.
for mod in usb_f_fs libcomposite btqcomsmd rfcomm wcn36xx usb_f_mass_storage usb_f_rndis qcom_q6v5_mss qcom_bam_dmux rpmsg_wwan_ctrl; do
  find "$STAGE/lib/modules/$release" -name "$mod.ko*" | grep -q .
done
cp "$OBJ/arch/arm64/boot/Image" "$DIST/Image"
cp "$OBJ/arch/arm64/boot/Image.gz" "$DIST/Image.gz"
cp "$OBJ/arch/arm64/boot/dts/qcom/msm8916-jz03-v20.dtb" "$DIST/"
bash "$BASE/scripts/verify-board.sh" "$DIST/msm8916-jz03-v20.dtb"
cp "$BASE/scripts/setup-debian.sh" "$DIST/"
cat "$DIST/Image.gz" "$DIST/msm8916-jz03-v20.dtb" > "$DIST/Image.gz-dtb"
dtc -I dtb -O dts "$DIST/msm8916-jz03-v20.dtb" > "$DIST/msm8916-jz03-v20.compiled.dts"
tar -C "$STAGE" -czf "$DIST/linux-modules-$release.tar.gz" "lib/modules/$release"
printf '%s\n' "$release" > "$DIST/kernel-release.txt"
{
  echo "source=https://github.com/torvalds/linux/tree/$EXPECTED"
  echo "build_config_source=https://github.com/msm8916-mainline/linux/blob/ea3a5c52f8f62f6464b6cdc06b700f0704f1c04a/arch/arm64/configs/msm8916_defconfig"
  echo "builder_commit=$(git -C "$BASE" rev-parse HEAD)"
  echo "kernelrelease=$release"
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
echo "Built $release; artifacts in $DIST"
