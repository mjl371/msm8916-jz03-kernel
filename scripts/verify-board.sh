#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
trap 'echo "Board check failed at line $LINENO" >&2' ERR
dt=$1
get() { fdtget -t x "$dt" "$1" "$2"; }
usb=/soc@0/usb@78d9000
modem=/soc@0/modem@4080000
tlmm=$(get /soc@0/pinctrl@1000000 phandle)
id=$(get /usb-id phandle)
test "$(get /usb-id id-gpio)" = "$tlmm 79 0"
test "$(get "$usb" extcon)" = "$id"
test "$(get "$usb/ulpi/phy" extcon)" = "$id"
test "$(fdtget "$dt" "$usb" dr_mode)" = peripheral
test "$(get /leds/dualsim-switch gpios)" = "$tlmm 15 0"
test "$(fdtget "$dt" /leds/dualsim-switch default-state)" = off
test "$(fdtget "$dt" /soc@0/remoteproc@a204000 status)" = okay
soc_nodes=$(fdtget -l "$dt" /soc@0)
regions=$(fdtget -l "$dt" /reserved-memory)
grep -Eq '^wcnss(@|$)' <<< "$regions"
grep -Eq '^venus(@|$)' <<< "$regions"
case ${2:-4g} in
  nomodem)
    if grep -Eq '@4080000$' <<< "$soc_nodes" ||
       grep -Eq '^(mpss|mba)(@|$)' <<< "$regions"; then
      echo "MSS or modem reservations still present" >&2
      exit 1
    fi
    test "$(fdtget "$dt" /soc@0/dma-controller@4044000 status)" = disabled
    echo "Verified USB, WCNSS and absence of MSS, MPSS and MBA"
    exit 0 ;;
  4g) ;;
  *) exit 2 ;;
esac
test "$(fdtget "$dt" "$modem" compatible)" = qcom,msm8916-mss-pil
test "$(fdtget "$dt" "$modem" status)" = okay
test "$(get "$modem/mpss" memory-region)" = "$(get /reserved-memory/mpss@86800000 phandle)"
test "$(get /reserved-memory/mpss@86800000 reg)" = "0 86800000 0 5500000"
mba=/reserved-memory/mba
if fdtget -p "$dt" "$mba@8ea00000" >/dev/null 2>&1; then mba=$mba@8ea00000; fi
test "$(get "$modem/mba" memory-region)" = "$(get "$mba" phandle)"
echo "Verified JZ03 USB, SIM select and MSS bindings"
