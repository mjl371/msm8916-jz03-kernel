#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
lk=e9c8b21735c13dd7ace808b1e35451638f0a0c6d
qt=0eef3b552b1ada848f22bad38ab2e40407307c5b
tmp=$(mktemp -d)
out="$tmp/dist"
mkdir "$out"
fetch() {
  git init -q "$tmp/$1"
  git -C "$tmp/$1" fetch -q --depth 1 "https://github.com/msm8916-mainline/$1.git" "$2"
  git -C "$tmp/$1" checkout -q --detach FETCH_HEAD
  test "$(git -C "$tmp/$1" rev-parse HEAD)" = "$2"
}
fetch lk2nd "$lk"
fetch qtestsign "$qt"
cd "$tmp/lk2nd"
git apply --check "$here/0001-batch-sparse-fill.patch"
git apply "$here/0001-batch-sparse-fill.patch"
python3 "$here/test-sparse-fill.py" "$tmp/lk2nd" | tee "$out/sparse-fill-test.txt"
cp "$here/msm8916-jz03.dts" lk2nd/device/dts/msm8916/
make -j"$(nproc)" TOOLCHAIN_PREFIX=arm-none-eabi- lk1st-msm8916 \
  LK2ND_BUNDLE_DTB=msm8916-jz03.dtb LK2ND_COMPATIBLE=xiaoxun,jz03
b=build-lk1st-msm8916
cp "$b/lk2nd/device/dts/msm8916/msm8916-jz03.dtb" "$out/jz03.dtb"
dtc -I dtb -O dts "$out/jz03.dtb" -o "$out/compiled.dts"
img="$out/aboot-jz03-lk1st-23.1-experimental.mbn"
python3 "$tmp/qtestsign/qtestsign.py" aboot "$b/emmc_appsboot.mbn" -v3 -o "$img"
arm-none-eabi-readelf -hl "$img" > "$out/elf.txt"
cat "$out/elf.txt"
python3 "$here/verify.py" "$img" "$out/jz03.dtb" | tee "$out/check.txt"
cp "$here"/{README.md,msm8916-jz03.dts,verify.py,build.sh,0001-batch-sparse-fill.patch,test-sparse-fill.py} "$out/"
{
  echo "LK1ST 23.1 $lk"
  echo "qtestsign $qt MBN v3 development packaging only"
  echo "JZ03 local FILL batching patch: $(sha256sum "$here/0001-batch-sparse-fill.patch" | cut -d' ' -f1)"
  echo "builder $(git -C "$here" rev-parse HEAD)"
  arm-none-eabi-gcc --version | head -1
  date -u
} > "$out/build-info.txt"
(cd "$out"; sha256sum * > SHA256SUMS)
cp -r "$out" "$here/../lk1st-dist"
