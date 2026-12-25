# JZ03 V20 Linux 7.4 mainline 实验编译

## 目标
保留现有 OpenStick Debian rootfs、分区表、设备专属 NV 与固件，仅测试 ARM64 内核、模块及设备树。源代码为 torvalds/linux v7.4（87b69755cfd30f028f8f8822a7f1ea88036f7d88），配置基线取自 msm8916-mainline/linux 的 msm8916_defconfig（ea3a5c52f8f62f6464b6cdc06b700f0704f1c04a），经 7.4 的 olddefconfig 重新解析，再验证关键配置。设备树从相同内核的 msm8916-ufi.dtsi 派生；JZ03 V20 已知 Reset GPIO8 低有效 / KEY_F1，红灯 GPIO6、绿灯 GPIO7 高有效。USB 按设备端 peripheral 使用。已核对用户私下提供的当前 Debian boot、运行 DTB 和配置；仍须以原厂 GPIO 为硬件证据，因为旧 Debian 来自其他型号。

**编译成功不等于设备可启动。** 目前是 experimental，保留 Android 备份与系统所有分区，不会自动刷机。仓库 android/ 下是原厂 Android 相关备份，不是当前可启动 Debian boot.img，禁止以其直接作为 Linux 打包模板。

## OpenXPlay 修复
- [上游 5d44ab9e2042](https://github.com/torvalds/linux/commit/5d44ab9e2042) 已包含在 7.4 btqcomsmd 中。脚本验证 usleep_range(1000, 10000) 存在，不重复打补丁。
- 启用 BT Classic/BLE、RFCOMM/TTY、btqcomsmd 模块，允许加载/卸载诊断；WCN36XX、WCNSS remoteproc/control 模块。
- 4G：QCOM Q6V5 MSS、BAM DMUX、QRTR/SMD、RPMSG 字符设备，保留原 ModemManager 与校准文件。
- USB：RNDIS、ECM/NCM、Mass Storage、ACM、FunctionFS、loopback，单一和复合 gadget 使用 ConfigFS；是否支持同时绑定由控制器端点资源与主机驱动决定。旧 g_ether / g_mass_storage 与 configfs gadget 不要同时抢 UDC。
- Venus V4L2、IPv6、ZRAM、nftables、WireGuard 等配置。
- [OpenXPlay UFI003 Device Support](https://github.com/OpenXPlay/OpenXPlay-Hardware/tree/main/UFI003) 的用户空间 bt-guard、配对窗口切换 Secure Connections、Wi-Fi 省电和 NM 扫描 MAC 策略不属于内核补丁；不把针对 5.15 的预编译 ko 装到新内核，也不自动覆盖 JZ03 Debian 的服务或固件。可在实机验证后再适配其 guard，正常保持 Secure Connections 开启，配对故障时才临时诊断（降低配对安全性），不要长期关闭。没有实测不能保证 0x05 消失。

## GitHub Actions
push 或手工 Run workflow。构建产物包含：
- Image / Image.gz / Image.gz-dtb；
- msm8916-jz03-v20.dtb 与反编译 DTS；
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

本地编译：Ubuntu 24.04/Debian 构建机安装 gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu bc bison flex libssl-dev libelf-dev build-essential git rsync kmod cpio device-tree-compiler xz-utils zstd 后执行 bash scripts/build-kernel.sh。

GPL-2.0-only：内核、设备树与配置源见固定上游和本仓库。

## 7.4 额外适配：实体 SIM 优先

- 两份原厂 FDT 均确认按键 GPIO8 低有效 KEY_F1、15 ms 消抖；GPIO6/7 红绿灯高有效。旧运行 DTB 是其他机型，GPIO37、20/22 不适用于 JZ03。
- 原厂 GPIO21 dualsim_switch_gpio 和 GPIO20 dualsim_hotdet_gpio 都通过 gpio-leds 以默认 off（低电平）初始化；Android init.rc 将两路 brightness 暴露给系统程序，但没有确定实体卡选择的电平。因此先复刻原厂默认低电平，保留两个 sysfs 控件供必要时实机确认，不自动轮询切换，不实现 eSIM 管理。若实体卡未识别，先根据当前硬件的线路、ModemManager SIM 状态确定原因，再由用户决定单个 GPIO 的试验，勿盲扫。
- 当前 Debian 原始 boot FDT 的 MPSS/MBA 均启用且固定地址，运行 FDT 却把 modem remoteproc@4080000 禁用并删掉 MPSS/MBA carveout。可能是引导链策略；检查是否有 /boot/lk2nd_rproc_mode（历史 lk2nd 支持 none/no-modem/all），不要未确认引导版本就修改。参考 https://github.com/msm8916-mainline/lk2nd/issues/113 。
- 7.4 保留 MPSS 0x86800000/85MiB、WCNSS 0x8df00000/6MiB、Venus 0x8e500000/5MiB、MBA 0x8ea00000/1MiB（来源是用户当前可启动 Debian 的原始 boot FDT；原厂 Android 旧 layout 不直接覆盖）。显式启用 MSS、BAM DMUX、QRTR/SMD、RPMSG WWAN，编译检查对应模块。
- MSS 驱动默认请求 mba.mbn 和 modem.mdt，WCNSS 请求 wcnss.mdt。优先使用从用户自己的 JZ03 原厂 modem 固件提取的原始文件；保留现有分区、NV 校准和厂商签名，绝不把其他型号的 modem 固件当作已验证匹配。rmtfs 读写校准数据依赖正确的原机分区布局，未经核对不要改变或替换校准区。
- 先执行 sudo sh check-cellular.sh：MSS status/remoteproc state -> firmware load -> QRTR 服务/QMI -> SIM -> registration -> data connection。不要把有 wwan0 当作已经有蜂窝联网。该脚本只读，不启用/改变蜂窝设置。
- 用户当前 Debian boot 的 ARM64 gzip + 单追加 DTB、v0 2048 page、kernel load 0x80080000、ramdisk 0x82000000、tags 0x81e00000。原 ramdisk 含旧内核模块，必须新生成匹配内核 initramfs，或在确认根盘驱动和文件系统内置后用临时无 ramdisk 镜像作独立测试。用户的完整 boot 和配置不提交到公开仓库。
