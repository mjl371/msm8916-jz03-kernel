#!/bin/sh
# Read-only: identify failure stage without modifying SIM selection, modem or bootloader.
set -u
echo '=== kernel ==='; uname -r
case "$(uname -r)" in
  *-jz03-nomodem-b*) echo "nomodem build: no MSS, QMI or SIM expected"; exit 0 ;;
esac
echo '=== modem DT status (bootloader may disable MSS) ==='
find /sys/firmware/devicetree/base -type d \( -name 'remoteproc@4080000' -o -name 'modem@4080000' \) | while IFS= read -r p; do
  printf '%s: ' "$p"; if [ -r "$p/status" ]; then tr -d '\000' < "$p/status"; else printf 'okay (no status property)'; fi; echo
done
if [ -r /boot/lk2nd_rproc_mode ]; then
  printf 'lk2nd_rproc_mode: '; cat /boot/lk2nd_rproc_mode
else echo 'No readable /boot/lk2nd_rproc_mode (not proof of bootloader behavior)'; fi
echo '=== remoteproc ==='
for p in /sys/class/remoteproc/remoteproc*; do
  [ -d "$p" ] || continue
  printf '%s ' "$p"; for f in name state firmware; do [ ! -r "$p/$f" ] || { printf '%s=' "$f"; tr '\n' ' ' < "$p/$f"; }; done; echo
done
echo '=== firmware names only ==='
for f in /lib/firmware/mba.mbn /lib/firmware/modem.mdt /lib/firmware/wcnss.mdt; do if [ -r "$f" ]; then ls -l "$f"; else echo "MISSING $f"; fi; done
echo '=== services ==='
for s in qrtr-ns rmtfs ModemManager; do printf '%s: ' "$s"; systemctl is-active "$s" 2>/dev/null || true; done
echo '=== SIM control levels (GPIO21 low: empty slot observed, inserted card pending) ==='
for f in /sys/class/leds/dualsim_switch_gpio/brightness /sys/class/leds/dualsim_hotdet_gpio/brightness; do if [ -r "$f" ]; then printf '%s=' "$f"; cat "$f"; fi; done
echo '=== network/QMI ==='
ip -brief link 2>/dev/null || true
ls -l /dev/wwan* /dev/cdc-wdm* 2>/dev/null || true
command -v qrtr-lookup >/dev/null && qrtr-lookup || true
if command -v mmcli >/dev/null; then
  mmcli -L
  mmcli -m 0 -K 2>/dev/null | grep -E 'modem\.generic\.(state|state-failed-reason|power-state|access-technologies|signal-quality|primary-port)|modem\.3gpp\.registration-state' || true
fi
echo '=== targeted kernel log (redact before sharing) ==='
dmesg | grep -Ei 'remoteproc|mpss|mba|modem|bam.dmux|qrtr|rmtfs|firmware|wcnss' | tail -120 || true
