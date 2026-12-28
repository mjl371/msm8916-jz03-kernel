# JZ03 LK1ST 构建

在 Actions 选择 **Build JZ03 LK1ST aboot**，在 main 上手动运行，或修改本目录触发。工作流仅编译和检查，不连接设备，不改写分区。它与 Linux 内核、Debian 镜像的构建相互独立。

目标是 MSM8916、512 MiB MTP 的 JZ03。按住 Reset 再上电，LK1ST 初始化时采样 TLMM GPIO8（上拉，低有效），将按下映射到 KEY_HOME，走上游 Fastboot 分支。松开按键正常上电使用上游启动流程。Linux 接管后使用自己的 KEY_F1 配置。这里没有把 Reset 配置为 9008，也没有修改短接线路。

LK1ST / Fastboot 期间由上游 `gpio-leds` 驱动（见 `lk2nd/device/leds.c` 与 `Documentation/dt-bindings.md` 的 GPIO leds 章节）DTS 将红灯 GPIO6 与绿灯 GPIO7（均高有效）配置为 `default-state = "on"`；进入 Linux 后由内核 DTS 接管 LED。实机 Fastboot 已验证只亮红灯；绿灯不亮不表示 Fastboot 失败，识别状态以 `fastboot devices` 为准。上游驱动只支持 `on` / `off` / `keep`，不支持闪烁。

- 基于 [LK1ST 23.1](https://github.com/msm8916-mainline/lk2nd/tree/23.1)，目标 lk1st-msm8916，固定选择 xiaoxun,jz03。提交和工具版本写入 build-info.txt。
- 基于 23.1 的本地补丁将 Android sparse `FILL` 改为最多 1 MiB、按存储扇区对齐的批量写入，并保留真实填充值（零也写入）、分区边界与长度校验；内存不足时自动缩小缓冲区，失败则返回 Fastboot 错误。GPIO、按键和引导逻辑不变。不修改分区表，不跳过 FILL。此改动由主机 C 模拟 MMC 回归测试验证，包括 2.7 GiB 填充、非零图案、末尾不满 1 MiB、边界、分配失败与写入失败；真实 eMMC 性能需实机验证。
- 产物含 MBN、内嵌 DTB、反编译 DTS、ELF 信息、校验结果、FILL 源码补丁和模拟测试结果与 SHA256SUMS。解压后用 `sha256sum -c SHA256SUMS` 校验。脚本检查 1 MiB 分区上限、ARM32 入口 0x8f600000、加载范围、板型及最终装载段中的完整按键 DTB。
- [qtestsign](https://github.com/msm8916-mainline/qtestsign) 只提供非安全启动开发板的 MBN v3 测试封装，不含厂商签名。Fastboot unlocked 不代表上一级引导器接受该文件。JZ03 实机已验证当前引导链和 Fastboot；其他设备的安全启动状态未经验证，不能据此推定可直接刷写。
- **刷写前确认设备型号及独立救援途径。** MBN 文件名为 `aboot-jz03-lk1st-23.1.mbn`，它属于 aboot，不是 Linux boot.img，不能用 fastboot boot 验证。错误的 aboot 可能同时导致系统和 Fastboot 无法启动。验证前需保留原机完整备份并确认独立救援途径。
- 本地构建需 Linux 大小写敏感文件系统及 ARM 裸机工具链，依赖见工作流。在新的仓库工作树执行 `bash lk1st/build.sh`，输出在 lk1st-dist/。不要提交设备备份、固件或设备标识。
