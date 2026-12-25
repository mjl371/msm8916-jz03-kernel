#!/bin/sh
# Read-only diagnostic, does not change config, reload modules, or flash.
set -u
echo "=== kernel / board ==="
uname -a
tr -d '\000' </proc/device-tree/model 2>/dev/null; echo
echo "=== module status ==="
lsmod
echo "=== kernel config ==="
if [ -r /proc/config.gz ]; then
  zcat /proc/config.gz | grep -E '^CONFIG_(BT_QCOMSMD|BT_RFCOMM|WCN36XX|QCOM_WCNSS|QCOM_BAM_DMUX|USB_CONFIGFS|VIDEO_QCOM_VENUS|IPV6)' || true
fi
echo "=== usb gadget ==="
for d in /sys/class/udc/*; do
  [ -d "$d" ] || continue
  echo "$d"; cat "$d/state" "$d/current_speed" "$d/maximum_speed" 2>/dev/null || true
done
echo "=== Bluetooth / Wi-Fi ==="
command -v btmgmt >/dev/null && btmgmt info || true
command -v iw >/dev/null && iw dev || true
echo "=== video and network ==="
ls -l /dev/video* 2>/dev/null || true
ip -brief link || true
command -v mmcli >/dev/null && mmcli -L || true
echo "=== targeted dmesg (may contain device identifiers; redact before public upload) ==="
dmesg | grep -Ei 'wcnss|btqcomsmd|Bluetooth|remoteproc|qcom|venus|ci_hdrc|mmc|firmware' | tail -150 || true
