# JZ03 V20 · MSM8916 Linux 内核

[main · 6.18 LTS](https://github.com/mjl371/msm8916-jz03-kernel/tree/main) 和 [linux-7.4 · 7.4 主线](https://github.com/mjl371/msm8916-jz03-kernel/tree/linux-7.4) 独立构建。在 [Actions](https://github.com/mjl371/msm8916-jz03-kernel/actions) 选择对应分支运行一次工作流，就会并行编译两个版本。推送内核配置、设备树、脚本、BUILD.md 或工作流修改也会触发构建。

## 选择版本

| 版本 | 蜂窝功能 | 内存 | 适用场景 |
| --- | --- | --- | --- |
| `4g` | 启用 MSS、QMI 和实体卡槽 | 为 MPSS 和 MBA 预留约 86 MiB | 需要 LTE 上网 |
| `nomodem` | 移除 MSS 节点，禁用基带 DMA，跳过 rmtfs | 取消 MPSS 85 MiB 和 MBA 1 MiB 的预留 | 只需 Wi-Fi、蓝牙或 USB 的大内存场景 |

两版均保留 WCNSS、USB RNDIS、ADB、蓝牙、UINPUT 和视频驱动。实际可用内存请以启动后的 `free -m` 为准。大内存版仍含通用驱动模块，设备树决定是否启动基带。切换版本需要更换启动镜像并重启。

## 版本号和产物

内核版本使用 `<Linux 版本>-jz03-<类型>-b<流水号>`。流水号来自 GitHub Actions 的 `github.run_number`，同一次运行的两版共用一个号。新运行递增，重跑原工作流沿用原号。构建时间（UTC）、重跑次数和源码提交记录在 `build-info.txt`。

| 分支示例 | 4G 版 | 大内存版 |
| --- | --- | --- |
| main | `6.18.71-jz03-4g-b128` | `6.18.71-jz03-nomodem-b128` |
| linux-7.4 | `7.4.0-jz03-4g-b129` | `7.4.0-jz03-nomodem-b129` |

例如 7.4 工作流第 129 次运行可下载 `jz03-linux-7.4.0-4g-b129.zip` 和 `jz03-linux-7.4.0-nomodem-b129.zip`。每版还有独立诊断包。内核包包含 Image、Image.gz、Image.gz-dtb、DTB、同版本模块、配置、校验清单、安装和检查脚本。构建会校验版本号、USB、WCNSS 和各版本的基带内存配置。

## 升级现有 OpenStick Debian

1. 选择一个版本，解压后运行 `sha256sum -c SHA256SUMS`。按照 [BUILD.md](BUILD.md) 安装对应模块、生成匹配的 initramfs 并用本机 Debian boot 备份打包。两个版本可并存于不同的模块目录，禁止混用模块与 initramfs。
2. **从旧版首次切换前**，核对并备份自定义配置，在目标设备执行一次 `sudo sh setup-debian.sh`。旧版 USB 服务依赖 modem 节点，新脚本改查 USB 节点，避免大内存版丢失 RNDIS 和 ADB。rmtfs 只在存在基带节点时启动，ZRAM 默认不开机启动。脚本选择 USB 网络模式，WinXPlay 可用 `wbd-mode.sh video` 切回显示模式。
3. 先用 `fastboot boot` 临时启动。核对 `uname -r`、`free -m`、`sh check-device.sh` 和 `sh check-cellular.sh`。大内存版预期没有蜂窝设备。固件和 NV 校准数据留在原机，Actions 不会刷机。

旧版 6.18.71 和 7.4.0 已验证实体卡 LTE、USB 和 Wi-Fi。新双版本构建需分别上机验证。Venus 视频固件仍需另行核对。

## 板级适配

JZ03 与 JZ02 的灯和按键不同。红灯 GPIO6、绿灯 GPIO7 高有效，Reset GPIO8 低有效。USB 控制器和 PHY 共用 GPIO121 检测。GPIO21 默认低电平选择实体卡槽，GPIO20 保持不变。4G 版通过 `modem@4080000` 兼容现有 LK1ST。
