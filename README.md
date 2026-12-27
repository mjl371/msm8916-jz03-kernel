# JZ03 · MSM8916 Linux 内核

`main` 分支同时整合 [Linux 6.18.71 LTS](https://github.com/gregkh/linux/tree/68322516d3972657bbf338e17fd1dcad276aa2ad) 和 [Linux 7.4 mainline](https://github.com/torvalds/linux/tree/87b69755cfd30f028f8f8822a7f1ea88036f7d88) 两个固定版本。在 [Actions](https://github.com/mjl371/msm8916-jz03-kernel/actions) 选择 `Build JZ03 Linux 6.18 LTS and 7.4 mainline` 运行一次工作流（或推送内核配置、设备树、脚本、BUILD.md、工作流修改到 `main`），会以 `KVER × VARIANT` 矩阵并行编译 4 份产物：两个内核版本各含 4g 与 nomodem 两版。

## LK1ST aboot 引导器

[JZ03 独立实验构建](lk1st/README.md) 由工作流 `Build JZ03 LK1ST aboot (experimental)` 编译（修改 `lk1st/**` 或手动运行触发），产物包名为 `jz03-lk1st-23.1-experimental-b<流水号>`，内含实验性 MBN、内嵌 DTB、反编译 DTS、ELF 信息、校验结果与 `SHA256SUMS`。

- 基于固定上游 [LK1ST 23.1](https://github.com/msm8916-mainline/lk2nd) 与 qtestsign MBN v3 开发封装（非安全签名，不含厂商签名），目标 `lk1st-msm8916`，匹配 `xiaoxun,jz03`，`lk2nd,dtb-files = "msm8916-jz03"`。
- **进入 Fastboot**：按住 Reset 再上电，LK1ST 初始化时采样 TLMM GPIO8（低有效、上拉）并映射到 KEY_HOME，走上游 Fastboot 分支；松开按键正常启动。Linux 接管后使用自己的 KEY_F1 配置。
- **Fastboot 指示**：LK1ST / Fastboot 期间通过上游 `gpio-leds` 驱动按 `default-state = "on"` 同时点亮红灯 GPIO6、绿灯 GPIO7（均高有效），便于确认设备处于引导器/Fastboot 状态；进入 Linux 后由内核 DTS 接管灯效。
- 板级 ID 与原机一致（`msm-id=<0xce 0>`、`board-id=<0x08 0x100>`），镜像为 ARM32 ELF 入口 `0x8f600000`，适配 1 MiB `aboot` 分区。刷写前需确认设备已解锁并保留完整备份：`fastboot flash aboot aboot-jz03-lk1st-23.1-experimental.mbn`。它属于 aboot，不是 Linux `boot.img`，不能用 `fastboot boot` 验证。

## 选择版本

| 内核版本 | 上游 | 板级差异 |
| --- | --- | --- |
| `6.18.71` | gregkh/linux v6.18.71 | 共用 `dts/msm8916-jz03.dts` |
| `7.4` | torvalds/linux v7.4 | 追加 `dts/jz03-7.4.dtsi`，显式指定 MPSS/WCNSS/Venus/MBA 固定预留并按地址命名 carveout 节点 |

| 变体 | 蜂窝功能 | 内存 | 适用场景 |
| --- | --- | --- | --- |
| `4g` | 启用 MSS、QMI 和实体卡槽 | 为 MPSS 和 MBA 预留约 86 MiB | 需要 LTE 上网 |
| `nomodem` | 移除 MSS 节点，禁用基带 DMA，跳过 rmtfs | 取消 MPSS 85 MiB 和 MBA 1 MiB 的预留 | 只需 Wi-Fi、蓝牙或 USB 的大内存场景 |

两版均保留 WCNSS、USB RNDIS、ADB、蓝牙、UINPUT 和视频驱动。实际可用内存请以启动后的 `free -m` 为准。大内存版仍含通用驱动模块，设备树决定是否启动基带。切换版本需要更换启动镜像并重启。

## 版本号和产物

内核版本使用 `<Linux 版本>-jz03-<类型>-b<流水号>`。流水号来自 GitHub Actions 的 `github.run_number`，同一次运行的 4 份产物共用一个号。新运行递增，重跑原工作流沿用原号。构建时间（UTC）、重跑次数、内核版本与源码提交记录在 `build-info.txt`。

| 内核 | 4G网络含基带版 | 无基带大内存版 |
| --- | --- | --- |
| 6.18.71 | `6.18.71-jz03-4g-b128` | `6.18.71-jz03-nomodem-b128` |
| 7.4 | `7.4.0-jz03-4g-b128` | `7.4.0-jz03-nomodem-b128` |

例如第 128 次运行可下载 `jz03-linux-6.18.71-4g-b128.zip`、`jz03-linux-6.18.71-nomodem-b128.zip`、`jz03-linux-7.4.0-4g-b128.zip`、`jz03-linux-7.4.0-nomodem-b128.zip`。每份还有独立诊断包 `jz03-<内核>-build-diagnostics-<变体>-b<流水号>`。内核包包含 Image、Image.gz、Image.gz-dtb、DTB、同版本模块、配置、校验清单、安装和检查脚本。构建会校验版本号、USB、WCNSS 和各版本的基带内存配置。

## Debian 13 镜像的 Wi-Fi 和蓝牙固件

[Debian 13 构建流程](.github/workflows/build-debian13.yml) 默认从 Debian 的 `firmware-qcom-soc` 安装 APQ8016 WCNSS（`CNSS-PR-2-0-1-2-c1-00074`），并校验 SHA-256。仅更新内核 ZIP 不会替换现有系统的固件。JZ03 的 Wi-Fi 校准文件和 4G 基带固件仍需自行提供，详见[镜像说明与回退方法](DEBIAN13.md#wcnss)。

JZ03 在 6.18.71-4g-b18 上使用此版本后蓝牙配对成功。启动时基带曾报 `coex_interface.c:530`，自动恢复后实测可通过 LTE 联网。Debian 13 镜像默认使用 7.4，仍需单独验证。

## 升级现有 OpenStick Debian

1. 选择一个版本与变体，解压后运行 `sha256sum -c SHA256SUMS`。按照 [BUILD.md](BUILD.md) 安装对应模块、生成匹配的 initramfs 并用本机 Debian boot 备份打包。不同内核版本与变体可并存于不同的模块目录，禁止混用模块与 initramfs。
2. **从旧版首次切换前**，核对并备份自定义配置，在目标设备执行一次 `sudo sh setup-debian.sh`。旧版 USB 服务依赖 modem 节点，新脚本改查 USB 节点，避免大内存版丢失 RNDIS 和 ADB。rmtfs 只在存在基带节点时启动，ZRAM 默认不开机启动。脚本选择 USB 网络模式，WinXPlay 可用 `wbd-mode.sh video` 切回显示模式。
3. 先用 `fastboot boot` 临时启动。核对 `uname -r`、`free -m`、`sh check-device.sh` 和 `sh check-cellular.sh`。大内存版预期没有蜂窝设备。固件和 NV 校准数据留在原机，Actions 不会刷机。

旧版 6.18.71 和 7.4.0 已验证实体卡 LTE、USB 和 Wi-Fi。当前整合构建需分别上机验证。Venus 视频固件仍需另行核对。

## 板级适配

JZ03 与 JZ02 的灯和按键不同。红灯 GPIO6、绿灯 GPIO7 高有效，Reset GPIO8 低有效。USB 控制器和 PHY 共用 GPIO121 检测。GPIO21 默认低电平选择实体卡槽，GPIO20 保持不变。4G 版通过 `modem@4080000` 兼容现有 LK1ST。
