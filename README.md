# msm8916-jz03-kernel
jz03和jz02相似，但是灯和按键不同

| 功能 | GPIO | 有效电平 |
| --- | --- | --- |
| 红色 LED | 6 | 高 |
| 绿色 LED | 7 | 高 |

## 内核升级

见 [构建、Debian 配置与实机验证](BUILD.md)。Actions 已包含 GPIO121 USB 检测、GPIO21 实体卡槽优先、LK1ST 基带节点适配及 setup-debian.sh。6.18 和 7.4 分支独立构建，升级请使用对应版本的模块与 initramfs。
