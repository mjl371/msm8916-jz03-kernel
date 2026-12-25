# JZ03 V20 原厂 Android boot.img 设备树分析

来源：仓库已上传的 android/21.boot.img（SHA256 47ebf5774de7331c26aa59c301ba387f04724e067d6a69ee661430ddf04ab48d）。只解析现有二进制的 boot header 和 FDT，没有执行其代码、修改镜像或复制固件。

## 确认 GPIO

原厂 boot 镜像为 32-bit ARM zImage、2048 B pages、独立 QCDT v2 表（8 条表项、2 个不同 FDT；包括普通 MTP 和 512MB MTP）。两个 FDT 都包含完全相同的按键和 LED 节点：

| 原厂节点 | GPIO | 极性 / 配置 |
|---|---:|---|
| /soc/gpio_keys/key_reset | 8 | ACTIVE_LOW、KEY_F1 (0x3b)、15ms debounce、pull-up、wakeup |
| /soc/gpio-leds/red | 6 | ACTIVE_HIGH、默认 on |
| /soc/gpio-leds/green | 7 | ACTIVE_HIGH、默认 off |
| /soc/gpio-leds/dualsim_switch_gpio | 21 | ACTIVE_HIGH、默认 off |
| /soc/gpio-leds/dualsim_hotdet_gpio | 20 | ACTIVE_HIGH、默认 off |

原厂 gpios 的首 cell 0x4f 指向 /soc/pinctrl@1000000/gp/msm_gpio 控制器；GPIO8 的实际 pinctrl 也明确为 pin 8、2 mA、pull-up。因此第一版实验 DTS 的 GPIO 8 按键和 6/7 LED 数值有原厂数据支持，而非猜测。GPIO20/21 的名字说明原厂有双 SIM 相关控制，不能直接推断成其他板子的 SIM 选择逻辑，第一版暂不驱动它们，待检查当前正常运行的 Linux DTS 和实机现象。

## 启动和保留内存

- Android boot kernel load address 0x80008000、ramdisk 0x81000000、tags 0x80000100、page 2048；QCDT 独立 DT 区为 292864 B。旧 ARM32 boot.img 不能直接当成目前 ARM64 Debian 内核的打包模板。
- FDT board-id = <8 0> / <8 0x100>；msm-id 包含 0xce、0xf8、0xf9、0xfa，均 soc revision 0。两份 FDT 由 QCDT 选择，不等于当前 Linux aboot 使用同样机制。仍需现有 Debian boot.img 和运行 FDT 确认。
- 厂商旧 DT 的保留区：external image 0x86000000/0x800000，modem/adsp 0x86800000/0x4e00000，peripheral 0x8b600000/0x600000。主线 msm8916-ufi.dtsi 默认 MPSS 0x86800000/0x5500000，WCNSS 等动态分配。不能据此盲改主线 reserved-memory；旧 Android bindings 与 mainline 不同，先比较当前能启动的 Linux DTS 的实值。
- 原厂 USB 节点 /soc/usb@78d9000 是 qcom,hsusb-otg，地址一致；旧厂商 PHY init sequence 不直接复制到主线 ChipIdea 驱动。

## 下一步只需当前 Debian 设备的三项资料

在设备上以 root 执行：
    mkdir -p /tmp/jz03-port
    zcat /proc/config.gz > /tmp/jz03-port/kernel.config
    cp /sys/firmware/fdt /tmp/jz03-port/current.dtb
    dtc -I fs -O dts /sys/firmware/devicetree/base > /tmp/jz03-port/current.dts
    dd if=/dev/disk/by-partlabel/boot of=/tmp/jz03-port/debian-boot.img bs=1M
    tar -czf /tmp/jz03-port.tar.gz -C /tmp jz03-port

请将这个压缩包私下发送，勿将可能含有设备标识、启动参数或证书的系统备份再次上传公开仓库。可先只发送 config 与 DTS/DTB，boot.img 用于判断打包格式和临时启动，文件较大可另传。无需提供基带校准分区、身份证书、MFi 私钥或其他敏感内容。
