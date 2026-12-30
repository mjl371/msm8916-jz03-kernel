# JZ03 · MSM8916 Linux 内核

[Actions](https://github.com/mjl371/msm8916-jz03-kernel/actions) 默认按 Linux **6.18 LTS** 和 **7.4 系列**的最新可用正式发行版进行构建。每个系列分别提供 4g 与 nomodem 两种变体；指定版本时只构建该系列所选版本。实际版本、上游提交和构建日期写入 `build-info.txt`，以产物内 `kernel-release.txt` 为准。详细的版本解析、回退、校验与本地编译命令见 [BUILD.md](BUILD.md)。

## 下载与刷机（JZ03 V20）

[2026.12.29 Release](https://github.com/mjl371/msm8916-jz03-kernel/releases/tag/jz03-2026.12.29) 提供 LK1ST 23.1 B9、Linux 6.18.71 / 7.4.0 B22（4g、nomodem）及 Debian 13 B20（7.4.0 4g）。维护者已确认 Debian 13 B20 实机可运行；B22 四种独立内核产物通过 CI，不代表所有组合都经过真机测试。Release 资产为原 Actions ZIP，附外层 SHA256SUMS，不受 Actions 构建清理影响。

| 下载项 | 用途 |
| --- | --- |
| `jz03-lk1st-23.1-b9.zip` | 仅在需要更换且确认引导链兼容时使用；已可使用 LK1ST 的设备通常无需再刷 aboot |
| `jz03-linux-*-b22.zip` | 已有 Debian 的内核升级；同版本模块、initramfs 与 boot 必须匹配，先临时启动 |
| `jz03-debian13-arm64-7.4.0-4g-b20-debug.zip` | 推荐 Fastboot 全新安装，包含 `boot.img`、`rootfs.sparse.img`、诊断镜像 |
| `jz03-debian13-arm64-7.4.0-4g-b20-raw.zip` | 同一系统的原始 ext4 zstd 镜像，用于私下加入校准/基带固件、SSH 公钥等 |
| `jz03-debian13-kernel-7.4.0-4g-b20.zip` | 与 Debian B20 原装内核完全匹配的模块及源码元信息；不要用 B22 模块代替 |

**首次安装先备份，确认设备型号、分区大小及独立恢复途径。** 保留 GPT、aboot、boot、rootfs 和设备专属 modemst1/modemst2/fsg/fsc、原厂固件等完整备份，存到 PC 私有目录。rootfs 备份应在离线或只读救援环境完成，不能把正在写入的文件系统直接当作一致快照。

### 固件准备（重要）

- 镜像已内置来自 Debian 签名软件包的 WCNSS APQ8016 2.x 和 Venus 1.8 固件、签名无线规则库及 Wi-Fi/蓝牙/蜂窝驱动。
- **仍需自行保留本机原厂 Wi-Fi NV 校准文件及 4G 基带文件！** `mba.mbn`、`modem.mdt` 与配套 `modem.bXX` 位于 `/usr/lib/firmware/`；`wlan/prima/WCNSS_qcom_wlan_nv.bin` 及同板配套配置文件在 `/usr/lib/firmware/wlan/prima/`。必要时同时保留原厂 `wcnss.mdt` + `wcnss.bXX` 作为回退。不要混搭不同固件版本的片段或使用其他设备的校准/NV。
- 原机有 modem FAT 分区时镜像可尝试只读导入可执行固件；已改为单 rootfs 的 JZ03 没有独立 modem FAT，**刷 rootfs 前务必从原系统或自己原厂备份提取固件**。否则可能出现 Wi-Fi/蓝牙不可用、蜂窝无法启动。具体私有注入命令见 [DEBIAN13.md](DEBIAN13.md#release-firmware)。Release 不附加设备专属校准、用户数据或私有系统备份。

### Fastboot 安装速览

1. 先下载外层 SHA256SUMS，核对 ZIP（Linux/WSL：`sha256sum -c SHA256SUMS --ignore-missing`；Windows：`Get-FileHash -Algorithm SHA256 <ZIP>` 对照清单），再解压并核对包内 SHA256SUMS。按住 Reset 上电进入 Fastboot，实机只亮红灯属于正常现象；以 `fastboot devices` 确认。若已经能正常进入 LK1ST Fastboot，跳过 aboot 刷写。首次更换 aboot 请先阅读 [LK1ST 注意事项](lk1st/README.md)，仅在确认安全启动兼容且有独立救援方式时执行 `fastboot flash aboot aboot-jz03-lk1st-23.1.mbn`。
2. 核查 `fastboot getvar partition-size:rootfs` 与 `fastboot getvar partition-size:boot`；默认镜像展开为 768 MiB，boot 分区至少容纳实际镜像（已验证布局为 64 MiB）。不要为了刷机删除分区或修改 GPT。已有 Debian 的原 rootfs 会被覆盖。
3. 若需注入本机固件优先下载 raw ZIP，按详细文档生成 `rootfs-local.sparse.img`。否则使用 debug ZIP 中的原始 sparse。两者选其一。备份完毕后在 Fastboot 执行：

   ```sh
   fastboot devices
   fastboot -S 64M flash rootfs rootfs.sparse.img
   # 若使用私下修改过的镜像，上一行改为 rootfs-local.sparse.img
   fastboot boot boot.img
   ```

4. 实测临时启动正常、USB RNDIS/ADB 可用后，再重新进入 Fastboot，固化**同一份** boot：

   ```sh
   fastboot flash boot boot.img
   fastboot reboot
   ```

5. 默认 USB 网段 `192.168.68.1/24`，Wi-Fi 热点 `JZ03` / `10.77.0.1/24`（历史 B20 为开放热点；当前构建默认 WPA2-PSK，密码见下），两者独立，均自动 DHCP。镜像没有公开统一 root 密码，可使用 USB ADB `adb shell passwd root` 设置密码后 `ssh root@192.168.68.1`，Wi-Fi SSH 仅允许公钥；公开默认热点密码或开放热点、USB root ADB 仅适用于可信调试环境。检查 `uname -r`、`df -h /`、`nmcli device status`、`mmcli -L`。
6. 若临时启动失败，不要固化 boot 或重复刷 aboot；使用救援/探针镜像定位，恢复同一备份的 rootfs 与 boot。如仅升级内核，保留原 boot 和旧模块即可回滚。完整步骤、raw 注入和故障排查见 [DEBIAN13.md](DEBIAN13.md#release-install)、[BUILD.md](BUILD.md)。

## LK1ST aboot 引导器

[JZ03 引导器构建](lk1st/README.md) 由工作流 `Build JZ03 LK1ST aboot` 编译（修改 `lk1st/**` 或手动运行触发），产物包名为 `jz03-lk1st-23.1-b<流水号>`，内含 MBN、内嵌 DTB、反编译 DTS、ELF 信息、校验结果与 `SHA256SUMS`。

- 基于固定上游 [LK1ST 23.1](https://github.com/msm8916-mainline/lk2nd) 与 qtestsign MBN v3 开发封装（非安全签名，不含厂商签名），目标 `lk1st-msm8916`，匹配 `xiaoxun,jz03`，`lk2nd,dtb-files = "msm8916-jz03"`。
- **进入 Fastboot**：按住 Reset 再上电，LK1ST 初始化时采样 TLMM GPIO8（低有效、上拉）并映射到 KEY_HOME，走上游 Fastboot 分支；松开按键正常启动。Linux 接管后使用自己的 KEY_F1 配置。
- **Fastboot 指示**：DTS 按默认状态配置红绿灯，JZ03 实机进入 Fastboot 时仅红灯亮，绿灯不亮。请用 `fastboot devices` 确认设备已进入 Fastboot，而不要仅凭 LED 判断。进入 Linux 后由内核 DTS 接管灯效。
- 板级 ID 与原机一致（`msm-id=<0xce 0>`、`board-id=<0x08 0x100>`），镜像为 ARM32 ELF 入口 `0x8f600000`，适配 1 MiB `aboot` 分区。刷写前需确认设备已解锁并保留完整备份：`fastboot flash aboot aboot-jz03-lk1st-23.1.mbn`。它属于 aboot，不是 Linux `boot.img`，不能用 `fastboot boot` 验证。

## 选择版本

| 内核版本 | 上游 | 板级差异 |
| --- | --- | --- |
| `6.18.x` | gregkh/linux 对应正式 tag | 共用 `dts/msm8916-jz03.dts` |
| `7.4.x` | gregkh/linux 对应正式 tag | 追加 `dts/jz03-7.4.dtsi`，显式指定 MPSS/WCNSS/Venus/MBA 固定预留并按地址命名 carveout 节点 |

### 手动指定内核版本

在 Actions 中选择内核工作流或 Debian 13 工作流，点击 **Run workflow**。可选 `kernel_version` 留空时，内核工作流编译两个系列的最新正式版，Debian 镜像默认同时构建两个系列的最新正式版（均为 4g）；输入 `6.18` 或 `7.4` 仅选择相应系列的最新正式版，输入完整版本号（例如 `6.18.71` 或 `7.4.0`）则精确选择该版本。不支持其他系列、RC 或任意分支，且未找到指定 tag 时直接失败，不静默改用别的版本。

```bash
gh workflow run build-kernel.yml -f kernel_version=6.18.71
gh workflow run build-debian13.yml -f kernel_version=7.4.0 -f rootfs_mib=768
```

| 变体 | 蜂窝功能 | 内存 | 适用场景 |
| --- | --- | --- | --- |
| `4g` | 启用 MSS、QMI 和实体卡槽 | 为 MPSS 和 MBA 预留约 86 MiB | 需要 LTE 上网 |
| `nomodem` | 移除 MSS 节点，禁用基带 DMA，跳过 rmtfs | 取消 MPSS 85 MiB 和 MBA 1 MiB 的预留 | 只需 Wi-Fi、蓝牙或 USB 的大内存场景 |

两版均保留 WCNSS、USB RNDIS、ADB、蓝牙、UINPUT 和视频驱动。实际可用内存请以启动后的 `free -m` 为准。大内存版仍含通用驱动模块，设备树决定是否启动基带。切换版本需要更换启动镜像并重启。

## 版本号和产物

内核版本使用 `<Linux 版本>-jz03-<类型>-b<流水号>`。流水号来自 GitHub Actions 的 `github.run_number`，默认同一次运行的 4 份产物共用一个号；指定一个版本时该版本的两种变体共用一个号。新运行递增，重跑原工作流沿用原号。构建时间（UTC）、重跑次数、内核版本与源码提交记录在 `build-info.txt`。

| 内核 | 4G网络含基带版 | 无基带大内存版 |
| --- | --- | --- |
| 6.18.71 | `6.18.71-jz03-4g-b128` | `6.18.71-jz03-nomodem-b128` |
| 7.4 | `7.4.0-jz03-4g-b128` | `7.4.0-jz03-nomodem-b128` |

以下以历史版号为命名示例（不是固定目标）：第 128 次运行可下载 `jz03-linux-6.18.71-4g-b128.zip`、`jz03-linux-6.18.71-nomodem-b128.zip`、`jz03-linux-7.4.0-4g-b128.zip`、`jz03-linux-7.4.0-nomodem-b128.zip`。每份还有独立诊断包 `jz03-<内核>-build-diagnostics-<变体>-b<流水号>`。内核包包含 Image、Image.gz、Image.gz-dtb、DTB、同版本模块、配置、校验清单、安装和检查脚本。构建会校验版本号、USB、WCNSS 和各版本的基带内存配置。

## Debian 13 镜像与硬件固件

USB RNDIS 默认管理地址为 `192.168.68.1/24`，电脑自动获取同网段 DHCP 地址，使用 `ssh root@192.168.68.1` （需预设密码或公钥）。 默认 Wi-Fi 热点 `JZ03`（WPA2-PSK/CCMP、2.4 GHz），网关 `10.77.0.1/24`，自动 DHCP；初始 8 位密码为 `JZ038916`，Wi-Fi SSH 仅公钥认证。默认密码随公共镜像发布，首次启动后建议改为自己的强密码。历史 B20/B23 为开放热点。

系统默认时区 `Asia/Shanghai`（UTC+8），预装 `systemd-timesyncd` 并开机启用，使用[阿里云公网 NTP](https://help.aliyun.com/zh/ecs/user-guide/alibaba-cloud-ntp-server/)（联网后同步）。

[Debian 13 构建流程](.github/workflows/build-debian13.yml) 默认从 Debian 的 `firmware-qcom-soc` 安装 APQ8016 WCNSS（`CNSS-PR-2-0-1-2-c1-00074`），并校验 SHA-256。仅更新内核 ZIP 不会替换现有系统的固件。JZ03 的 Wi-Fi 校准文件和 4G 基带固件仍需自行提供，详见[镜像说明与回退方法](DEBIAN13.md#wcnss)。

JZ03 在 6.18.71-4g-b18 上使用此版本后蓝牙配对成功。启动时基带曾报 `coex_interface.c:530`，自动恢复后实测可通过 LTE 联网。Debian 13 B20（7.4.0 4g）已实机运行；后续默认同时构建 6.18 与 7.4 系列 4g 镜像，各版本仍需单独验证。

### 关键软件包和 Venus 固件

- 内核编译环境：`build-essential`、`gcc-aarch64-linux-gnu`、`binutils-aarch64-linux-gnu`、`bc`、`bison`、`flex`、`libssl-dev`、`libelf-dev`、`device-tree-compiler`、`kmod`、`rsync`、`cpio`、`xz-utils`、`zstd`。
- 镜像环境：`debootstrap`、`debian-archive-keyring`、`ca-certificates`、`e2fsprogs`、`util-linux`、`android-sdk-libsparse-utils`、`busybox-static`、`python3`、`openssl`、`openssh-client`。
- rootfs 关键包：systemd、systemd-timesyncd、tzdata、NetworkManager、BlueZ、ModemManager、rmtfs、QRTR/QMI、OpenSSH、adbd、nftables、v4l-utils、firmware-qcom-soc、wireless-regdb 等；常用工具包含 nano、vim-tiny、jq、wget、tcpdump、iperf3、htop、lsof、ca-certificates、rsync、unzip、zstd。完整逐项清单、来源、安装依赖及本地构建见 [DEBIAN13.md](DEBIAN13.md)，产物内 `packages-installed.tsv` 列出实际版本、架构和包大小，`packages-manual.txt` 记录手动安装标记。
- Venus 1.8：由已签名 Debian trixie `firmware-qcom-soc` 包提供，存于 `/usr/lib/firmware/qcom/venus-1.8/venus.mbn`。CI 校验输入固件和最终 ext4 文件内容的 SHA-256；两类 ZIP 附带 `venus-firmware.txt` 和包版权说明。详见 [Venus 固件说明](DEBIAN13.md#qualcomm-venus-18-视频固件)。内核 ZIP 不会自动修改现有系统中的固件；真机编解码仍需验证。

## Actions 自动清理

`Prune old build runs` 每周一 UTC 03:00（北京时间 11:00）执行。按 **工作流分别** 保留最近 3 次成功运行；内核矩阵一次算一条，Debian 13、LK1ST 各有自己的 3 条。以创建时间倒序排列，清理保留边界之前已结束的旧运行及附属 Artifacts、日志，边界之后的失败日志保留供排错。若成功不足 3 次，暂不清理。排队、执行中、其他工作流以及 Release/Tag 均不受影响。现有 Artifacts 有 GitHub 的独立过期策略，清理不会延长其寿命。

首次手动运行推荐保留 `dry_run=true`（只列出 KEEP / WOULD DELETE）。确认无误后可设置 `dry_run=false` 执行清理；定时运行使用实际清理模式。工作流最小权限为 `contents: read` 和 `actions: write`。

```bash
# 本地策略单元测试、GitHub API 只读预演
python3 scripts/test-cleanup-build-runs.py
python3 scripts/cleanup-build-runs.py --repo mjl371/msm8916-jz03-kernel
# GitHub CLI 已登录时手动启动预演
gh workflow run cleanup-build-runs.yml -f dry_run=true
```

## 升级现有 OpenStick Debian

1. 选择一个版本与变体，解压后运行 `sha256sum -c SHA256SUMS`。按照 [BUILD.md](BUILD.md) 安装对应模块、生成匹配的 initramfs 并用本机 Debian boot 备份打包。不同内核版本与变体可并存于不同的模块目录，禁止混用模块与 initramfs。
2. **从旧版首次切换前**，核对并备份自定义配置，在目标设备执行一次 `sudo sh setup-debian.sh`。旧版 USB 服务依赖 modem 节点，新脚本改查 USB 节点，避免大内存版丢失 RNDIS 和 ADB。rmtfs 只在存在基带节点时启动，ZRAM 默认不开机启动。脚本选择 USB 网络模式，WinXPlay 可用 `wbd-mode.sh video` 切回显示模式。
3. 先用 `fastboot boot` 临时启动。核对 `uname -r`、`free -m`、`sh check-device.sh` 和 `sh check-cellular.sh`。大内存版预期没有蜂窝设备。固件和 NV 校准数据留在原机，Actions 不会刷机。

旧版 6.18.71 和 7.4.0 已验证实体卡 LTE、USB 和 Wi-Fi。当前整合构建需分别上机验证，包括 Venus 硬件编解码。

## 板级适配

JZ03 与 JZ02 的灯和按键不同。红灯 GPIO6、绿灯 GPIO7 高有效，Reset GPIO8 低有效。USB 控制器和 PHY 共用 GPIO121 检测。GPIO21 默认低电平选择实体卡槽，GPIO20 保持不变。4G 版通过 `modem@4080000` 兼容现有 LK1ST。

### WCN3620 Wi-Fi instability test

The 6.18 and 7.4 builds include separately switchable WCN3620 power-save,
rate-adaptation/Bluetooth-coexistence and WPA2 AP group-key fixes, plus
selected driver robustness fixes. See [Wi-Fi stability candidates and
A/B test instructions](BUILD.md#wcn3620-wi-fi-stability-candidate-2026-12-31).
The new driver requires real JZ03 Wi-Fi/Bluetooth stability testing.
