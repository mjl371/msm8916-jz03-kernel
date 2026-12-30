#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
src=${1:?Usage: apply-wcn36xx.sh LINUX_SOURCE}
patch="$(cd "$(dirname "$0")" && pwd)/patches/wcn36xx-jz03-stability.patch"
test -f "$src/drivers/net/wireless/ath/wcn36xx/main.c"
# A local rebuild may reuse a tree already patched. Never apply with fuzz or
# silently skip a conflicting upstream change; inspect/rebase it first.
if git -C "$src" apply --check "$patch" 2>/dev/null; then
    git -C "$src" apply "$patch"
elif git -C "$src" apply --reverse --check "$patch" 2>/dev/null; then
    echo "WCN36XX stability patch already applied"
else
    echo "WCN36XX stability patch conflicts with the resolved kernel; review/rebase required" >&2
    git -C "$src" apply --check "$patch"
    exit 1
fi
git -C "$src" apply --reverse --check "$patch"
echo "Verified WCN36XX stability patch applied"
