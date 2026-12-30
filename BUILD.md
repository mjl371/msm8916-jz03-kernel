# JZ03 Linux 6.18 / 7.4 动态版本编译

## JZ03 升级与复用

6.18.71 和 7.4.0 的前一版已在 JZ03 启动。新构建在同一个 `main` 分支同时提供两个内核版本，按 `KVER`（6.18 / 7.4）与 `VARIANT`（4g / nomodem）组合，共 4 个独立产物；内核后缀为 `-jz03-<版本类型>-b<流水号>`。nomodem 在编译时移除 MSS 和 MPSS、MBA 预留区，保留 WCNSS。下文基带、SIM 与蜂窝检查仅适用于 4g。两版均需单独测试。

1. `scripts/build-kernel.sh` 通过 `KVER` 解析上游正式 tag 并校验 commit，产物名自动读取 kernel-release.txt。保留 dts、configs 和 scripts；`dts/msm8916-jz03.dts` 为两版共用板级配置，7.4 另追加 `dts/jz03-7.4.dtsi`。构建脚本只在专用源码工作树修改 msm8916.dtsi，不要用该工作树构建其他板型。verify-board.sh 校验最终 DTB。若上游节点改变，先核对绑定再更新检查。
2. 在目标 Debian 核对 SHA256SUMS，按下文安装同版本模块，把 kernel.config 复制到 /boot/config-<kernelrelease>，用 mkinitramfs -c gzip -o initrd.img <kernelrelease> 生成新 ramdisk。用正常启动的原机 Debian boot 作模板，打包时传入 --ramdisk initrd.img。不要复用其他版本的 initramfs。
3. 仅针对已有 Mobian USB、NetworkManager 的 USB 共享连接、adbd 和只读 rmtfs 的 OpenStick Debian，在首次升级时执行 sudo sh setup-debian.sh。已安装旧版 618-modules.conf 的设备也要执行一次，让 USB 预加载独立于基带节点。脚本覆盖同名的两个 systemd drop-in 和 95-jz03-usb0.conf，启用 USB 和 rmtfs 自启动，禁用 zramswap 自启动，创建 /etc/wbd-autostart.off。不会安装固件、改写 NV、重启或刷机。已有自定义配置请先备份。保留内核 ZRAM 能力。
4. 通过 fastboot boot 临时验证。检查 RNDIS、ADB、蓝牙和 sh check-cellular.sh。安装 WinXPlay 的设备可用 wbd-mode.sh video 或 wbd-mode.sh net 切换。显示模式会占用控制器，切换前保留 Wi-Fi 管理。

### 已验证的板级差异和限制

- USB 控制器与 PHY 共用 GPIO121 上拉检测。预加载 libcomposite、usb_f_fs、usb_f_rndis，允许 NetworkManager 管理 usb0。
- 本机 LK1ST 在临时启动时未采纳 /boot/lk2nd_rproc_mode 中的 all。使用 modem@4080000 保留 MSS 及 MBA/MPSS 预留内存，驱动 compatible 不变。只读 rmtfs 在设备就绪后启动。参考 [lk2nd 旧版节点匹配逻辑](https://github.com/msm8916-mainline/lk2nd/blob/0.11.0/lk2nd/lk2nd-rproc.c)。
- GPIO21 默认低时空槽返回 sim-missing，原先高电平可识别贴片卡。保持 GPIO20 不变。插入实体卡后的注册、联网尚待实测。贴片卡曾被拒绝注册，主动全网扫描曾触发固件崩溃，检查脚本不发起扫描。
- 蓝牙配对与 iAP2 通信已在基线观察到。新增 INPUT_UINPUT 供 AVRCP 使用，媒体按键及重启回连仍需测试。Debian 13 构建已加入 Venus 1.8 固件来源及校验；实机加载与编解码仍需测试（详见 DEBIAN13.md）。

## 目标

保留现有 OpenStick Debian rootfs、分区表、设备专属 NV 与固件，仅测试 ARM64 内核、模块及设备树。两个版本均使用同一配置基线，经各自内核的 olddefconfig 重新解析，再验证关键配置：

| KVER series | Upstream source | Selection |
| --- | --- | --- |
| `6.18` | [gregkh/linux](https://github.com/gregkh/linux/tags) | Latest numeric 6.18.x stable release |
| `7.4` | [gregkh/linux](https://github.com/gregkh/linux/tags) | Latest numeric 7.4.x stable release (base v7.4 if no patch release) |

配置基线取自 msm8916-mainline/linux 的 msm8916_defconfig（ea3a5c52f8f62f6464b6cdc06b700f0704f1c04a）。设备树从相同内核的 msm8916-ufi.dtsi 派生；JZ03 已知 Reset GPIO8 低有效 / KEY_F1（15 ms 消抖），红灯 GPIO6、绿灯 GPIO7 高有效。USB 按设备端 peripheral 使用。已核对用户私下提供的当前 Debian boot、运行 DTB 和配置；仍须以原厂 GPIO 为硬件证据，因为旧 Debian 来自其他型号。

**编译成功不等于设备可启动。** 目前是 experimental，保留 Android 备份与系统所有分区，不会自动刷机。仓库 android/ 下是原厂 Android 相关备份，不是当前可启动 Debian boot.img，禁止以其直接作为 Linux 打包模板。

## OpenXPlay 修复
- [上游 5d44ab9e2042](https://github.com/torvalds/linux/commit/5d44ab9e2042) 已包含在 6.18.71 和 7.4 btqcomsmd 中。脚本验证 usleep_range(1000, 10000) 存在，不重复打补丁。
- 启用 BT Classic/BLE、RFCOMM/TTY、btqcomsmd 模块，允许加载/卸载诊断；WCN36XX、WCNSS remoteproc/control 模块。
- 4G：QCOM Q6V5 MSS、BAM DMUX、QRTR/SMD、RPMSG 字符设备，保留原 ModemManager 与校准文件。
- USB：RNDIS、ECM/NCM、Mass Storage、ACM、FunctionFS、loopback，单一和复合 gadget 使用 ConfigFS；是否支持同时绑定由控制器端点资源与主机驱动决定。旧 g_ether / g_mass_storage 与 configfs gadget 不要同时抢 UDC。
- cfg80211 强制验证无线规则库签名（`CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=y`），仅使用内核上游自带的 regdb 证书（`CONFIG_CFG80211_USE_KERNEL_REGDB_KEYS=y`，额外证书目录为空）。构建产物包含 `regdb-trusted-certs.pem`，供 Debian 镜像构建核验规则库签名。
- Venus V4L2、IPv6、ZRAM、nftables、WireGuard 等配置。
- [OpenXPlay UFI003 Device Support](https://github.com/OpenXPlay/OpenXPlay-Hardware/tree/main/UFI003) 的用户空间 bt-guard、配对窗口切换 Secure Connections、Wi-Fi 省电和 NM 扫描 MAC 策略不属于内核补丁；不把针对 5.15 的预编译 ko 装到新内核，也不自动覆盖 JZ03 Debian 的服务或固件。可在实机验证后再适配其 guard，正常保持 Secure Connections 开启，配对故障时才临时诊断（降低配对安全性），不要长期关闭。没有实测不能保证 0x05 消失。

## 内核版本选择

- Blank input: kernel workflow resolves both supported series; Debian workflow resolves both supported series, 4g only.
- `6.18` or `7.4`: resolve latest stable numeric tag in that series.
- `6.18.71`, `7.4.2`: request that exact upstream release (must exist). Use
  `6.18.0` / `7.4.0` for the initial tag `v6.18` / `v7.4`.
  Release candidates, unsupported series, and arbitrary refs are rejected.
- Resolution uses upstream Git tags and peeled commit IDs, excludes prereleases,
  and sorts patch versions numerically. When the stable mirror cannot be queried or
  lacks a previously verified release, automatic mode warns and falls back to the
  known-good tags and immutable commits recorded in `scripts/resolve-kernel.py`.
  Exact requests never silently fall back. A mismatched known tag or fetched
  commit fails the build. The build's DTB, Kconfig and driver checks remain mandatory;
  a newly published patch is not automatically a hardware-tested release.

Local examples (Linux host with Python 3, git and normal build dependencies):

```sh
python3 scripts/test-resolve-kernel.py
python3 scripts/resolve-kernel.py --matrix
python3 scripts/resolve-kernel.py 7.4
KVER=7.4 VARIANT=4g bash scripts/build-kernel.sh
KVER=6.18.71 VARIANT=nomodem bash scripts/build-kernel.sh
```

`kernel-release.txt`, `build-info.txt` and the Actions summary report the actual
release, upstream tag and commit. Use these for exact reproduction; an automatic
selection may change on the next run.


## GitHub Actions
`main` 推送或手工触发时，`.github/workflows/build-kernel.yml` 默认先解析两个系列，再展开 4g / nomodem 矩阵。Debian 13 默认同时选择两个系列最新正式版本（均为 4g），两者均支持 workflow_dispatch 和 workflow_call 的可选 `kernel_version` 参数。构建产物包含：
- Image / Image.gz / Image.gz-dtb；
- msm8916-jz03.dtb 与反编译 DTS；
- linux-modules-<kernelrelease>.tar.gz、kernel.config、kernel-release.txt、build-info.txt、SHA256SUMS；
- 实机检查脚本、离线 boot v0 打包辅助工具（不写设备）。
- source-overlays：配置、DTS、构建脚本和 Linux COPYING；对应内核源码为 build-info 给定固定上游 commit。不要分发设备固件或当前系统日志。

## 第一步：备份当前正常的 Debian 启动环境
在设备上操作，备份到安全位置（不要上传公网）。先确认 boot 分区链接和可用空间。
    sudo dd if=/dev/disk/by-partlabel/boot of=/tmp/jz03-debian-boot-backup.img bs=1M
    sha256sum /tmp/jz03-debian-boot-backup.img
    sudo sh -c 'zcat /proc/config.gz > /tmp/jz03-running.config'
    sudo cp /sys/firmware/fdt /tmp/jz03-running.dtb
    sudo dtc -I fs -O dts -o /tmp/jz03-running.dts /sys/firmware/devicetree/base
    cat /proc/cmdline
    uname -r

现有 rootfs 必须保持原样；备份好原 boot 并把副本复制到 PC，确保能够用原有恢复方式返回。若原 bootloader 不支持临时 fastboot boot，先暂停，不建议盲刷。

## 第二步：准备新模块和临时启动镜像
核对 GitHub artifact SHA256SUMS。模块的版本必须与 kernel-release.txt 完全相同，不覆写原有 5.15 模块。先检查 tar 清单、存储空间。
    tar -tzf linux-modules-<kernelrelease>.tar.gz | head
    sudo tar --no-same-owner -xzf linux-modules-<kernelrelease>.tar.gz -C /
    sudo depmod -a <kernelrelease>

repack-boot.py 仅支持无签名、无独立 DT/second、标准 v0、gzip 单 FDT 直接追加布局。它读取当前 Debian 的真实 boot 头，保留 load addr、page size 和 cmdline，不把 Android 工厂镜像作为模板。如果当前 Debian ramdisk 非空，需要为新内核生成匹配 initramfs（设备现有 initramfs-tools 环境、先确认模块完整），不能重用旧 ramdisk。若原本无 ramdisk，且 rootfs 位于已内建的 eMMC/ext4 与有效 root= 参数，可直接打包。
    python3 repack-boot.py jz03-debian-boot-backup.img Image.gz-dtb jz03-test-boot.img --inspect
    python3 repack-boot.py jz03-debian-boot-backup.img Image.gz-dtb jz03-test-boot.img
或使用 --ramdisk NEW_INITRAMFS。仅确认 no-ramdisk 能启动时才使用 --no-ramdisk。有签名、QCDT、多 DTB、其他格式会拒绝自动生成。旧 DT 的 qcom,msm-id/board-id 以及内存布局仍须与候选比较，不能靠脚本保证 aboot 接受。

只有确认原引导链支持临时启动且备份可恢复时，才尝试用户亲自运行 fastboot boot jz03-test-boot.img。不要直接 fastboot flash boot；不要修改 aboot/rootfs/modem 分区。

## 第三步：实机验收
优先串口或独立 Wi-Fi 管理，避免 USB gadget 测试断开 SSH。
    uname -r
    sudo sh check-device.sh

依次确认系统启动、eMMC/rootfs；LED 与 Reset 按键；UDC 枚举与 high-speed；单独 RNDIS，再单独 Mass Storage，最后尝试复合 gadget；WCN36XX、BT HCI 与 RFCOMM、iPhone 配对/重连；ModemManager/4G；/dev/video* 与实际解码。保留日志；公开前去除设备地址、IMEI、序列号、Wi-Fi 凭据等。发现异常先回旧内核。

本地编译：Ubuntu 24.04/Debian 构建机安装 gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu bc bison flex libssl-dev libelf-dev build-essential git rsync kmod cpio device-tree-compiler xz-utils zstd 后执行 `KVER=6.18 VARIANT=4g BUILD_NUMBER=128 DIST_DIR="$PWD/dist/6.18-4g-b128" bash scripts/build-kernel.sh`。将 `KVER` 改为 `7.4`、`VARIANT` 改为 `nomodem` 即可构建其他组合（共 4 种）；输出目录必须为空。`bash scripts/build-kernel.sh --list-kernels` 可列出支持的版本。

## 7.4 额外适配：实体 SIM 优先
- 两份原厂 FDT 均确认按键 GPIO8 低有效 KEY_F1、15 ms 消抖；GPIO6/7 红绿灯高有效。旧运行 DTB 是其他机型，GPIO37、20/22 不适用于 JZ03。
- 7.4 的 4g 版通过 `dts/jz03-7.4.dtsi` 保留 MPSS 0x86800000/85MiB、WCNSS 0x8df00000/6MiB、Venus 0x8e500000/5MiB、MBA 0x8ea00000/1MiB（来源是用户当前可启动 Debian 的原始 boot FDT；原厂 Android 旧 layout 不直接覆盖），并把上游 carveout 节点改名为带地址的形式以匹配旧 bootloader。显式启用 MSS、BAM DMUX、QRTR/SMD、RPMSG WWAN，编译检查对应模块。
- MSS 驱动默认请求 mba.mbn 和 modem.mdt，WCNSS 请求 wcnss.mdt。优先使用从用户自己的 JZ03 原厂 modem 固件提取的原始文件；保留现有分区、NV 校准和厂商签名，绝不把其他型号的 modem 固件当作已验证匹配。rmtfs 读写校准数据依赖正确的原机分区布局，未经核对不要改变或替换校准区。
- 先执行 sudo sh check-cellular.sh：MSS status/remoteproc state -> firmware load -> QRTR 服务/QMI -> SIM -> registration -> data connection。不要把有 wwan0 当作已经有蜂窝联网。该脚本只读，不启用/改变蜂窝设置。
- 用户当前 Debian boot 的 ARM64 gzip + 单追加 DTB、v0 2048 page、kernel load 0x80080000、ramdisk 0x82000000、tags 0x81e00000。原 ramdisk 含旧内核模块，必须新生成匹配内核 initramfs，或在确认根盘驱动和文件系统内置后用临时无 ramdisk 镜像作独立测试。用户的完整 boot 和配置不提交到公开仓库。

GPL-2.0-only：内核、设备树与配置源见固定上游和本仓库。

### WCN3620 Wi-Fi stability candidate (2026-12-31)

Both Linux series apply the same context-checked driver patch,
`scripts/patches/wcn36xx-jz03-stability.patch`. CI checks the actual
packaged module and exports its parameter list and patch SHA-256.
This is not a claim that JZ03's disconnections have been fixed on hardware.

Sources:

- [OpenWrt 478: disable WCN3620 station powersave](https://github.com/akbar-npj/msm8916-openwrt/blob/6ad7f7f4c9233caa8fbc95405c3ba8b01bc9a375/openwrt-overlay/package/kernel/mac80211/patches/ath/478-wcn36xx-disable-wcn3620-powersave.patch).
  The firmware may park until an SMD transaction wakes the radio. The OpenWrt
  project documents JZ02/UFI003 symptoms, but its power-save patch is a candidate.
- [Upstream WCN3620 packet-loss patch v2](https://lore.kernel.org/linux-wireless/20261220-wcn36xx-wcn3620-v2-1-24904fad@gmail.com/),
  authored by Reandy Nur Haqi: separate 46-element WCN3620 HAL config with
  dynamic rate-adaptation start disabled (0) and Bluetooth coexistence mode 2
  (PTA only). Android Redmi 4A/Motorola tests do not establish older MSM8916
  WCNSS compatibility.
- [OpenWrt Wi-Fi patch collection](https://github.com/akbar-npj/msm8916-openwrt/tree/6ad7f7f4c9233caa8fbc95405c3ba8b01bc9a375/openwrt-overlay/package/kernel/mac80211/patches/ath).
  Adapted 450 (multicast programming only on associated STA with valid BSS),
  459/461 (scan/RX band and survey guards, including missing current channel),
  468 (do not permanently latch aggregation on transient TX BA failure),
  471/472 (software CCMP AP GTK and correct RX decryption flags; OpenWrt
  verified fresh ARP on another WCN3620 board),
  a limited subset of 460/462 (clear failed scan start and ignore completion
  without a pending scan), 473 (HAL short-message check), 474/475 (SMEM
  reference cleanup on probe failure), and 477 (bound teardown after a dead
  firmware timeout). Original patch authors are credited in the patch.
  The full 15s asynchronous scan watchdog was not imported: a late firmware
  indication could complete a subsequent scan without an identifier. No
  AP+STA interface expansion, WPA3/PMF change, arbitrary debugfs writes,
  thermal/power-control tuning, global cfg80211 changes, or unrelated
  remoteproc recovery patches were imported. OpenWrt's RA=135 experiment
  conflicts with the packet-loss patch's RA=0 and is not applied.

The three WCN3620-specific defaults are independently selectable at module
load (read-only in sysfs until reload/reboot):

| Option | Default | Effect |
| --- | --- | --- |
| `wcn3620_disable_ps` | Y | Do not advertise mac80211 SUPPORTS_PS or HAL STA_POWERSAVE |
| `wcn3620_stability_cfg` | Y | Select the 46-entry WCN3620 RA=0, BTC=2 table (other RF profiles unchanged) |
| `wcn3620_sw_ap_gtk` | Y | Keep only AP CCMP group keys in software; unicast PTK stays in hardware |

Compare the actual old B24 kernel against the new candidate on the same
device, firmware, NV, channel, encryption, and phone. Use direct USB
management (not Wi-Fi) for commands. Keep the known-working boot image and
matching modules, and follow the temporary-boot/rollback procedure above;
do not overwrite an existing kernel's module directory with an unmatched
module. This patch changes neither wireless regulatory trust nor factory
calibration, firmware, Bluetooth driver, cellular, or rootfs defaults.

Read-only checks on the board after boot:

```sh
uname -r
modinfo wcn36xx | grep -E 'filename:|vermagic:|wcn3620_'
for p in wcn3620_disable_ps wcn3620_stability_cfg wcn3620_sw_ap_gtk; do
  printf '%s=' "$p"; cat "/sys/module/wcn36xx/parameters/$p"
done
dmesg | grep -Ei 'JZ03 WCN3620|wcn36xx|wcnss|remoteproc'
iw dev
iw dev wlan0 get power_save
iw dev wlan0 link
iw dev wlan0 station dump
journalctl -b -k --no-pager | grep -Ei 'wcn36xx|wcnss|beacon|scan|timeout|firmware'
```

Substitute the real interface name for wlan0. For AP mode, assess the
client's link and fresh ARP/mDNS; `get power_save`/link output may not apply.
Run at least 30 minutes of client-to-gateway pings, 10 minutes bidirectional
iperf3, repeated idle/wake and reconnect, and Bluetooth/CarPlay traffic in
both STA and WPA2 AP modes. Record packet loss, disconnects, throughput and
firmware timeouts. Do not use a monitor interface on WCN3620 during this
test (reported firmware hang in the referenced OpenWrt project).

If the default arm regresses, use a persistent control file from USB SSH,
e.g. `/etc/modprobe.d/jz03-wcn3620-test.conf`, with exactly one comparable
change per reboot:

```conf
options wcn36xx wcn3620_disable_ps=0 wcn3620_stability_cfg=1 wcn3620_sw_ap_gtk=1
```

Next separately compare `wcn3620_disable_ps=1 wcn3620_stability_cfg=0
wcn3620_sw_ap_gtk=1` and then `wcn3620_sw_ap_gtk=0` if AP broadcast fails.
Remove the test file to restore defaults. Switching all three to zero
restores the old per-chip options only; the generic safety fixes remain,
so B24 is the true unpatched baseline. Retain both old and new module trees.
