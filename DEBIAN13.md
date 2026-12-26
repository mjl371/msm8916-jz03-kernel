# JZ03 Debian 13 ARM64 4G 镜像（USB root 调试版）

在当前 linux-7.4 分支的 JZ03 4G (实体 SIM) 适配上重新编译内核、构建全新 Debian 13 trixie ARM64 最小系统，而不是升级/复制旧 OpenStick 系统。内核变更后仍须实机验证。此分支的 CI 不会操作任何真实设备。

## 实测 GPT

新 LK1ST 已确认可用。现有 eMMC 3909091328 bytes：boot 64 MiB，rootfs（mmcblk0p14，GPT 名 rootfs）3537878528 bytes（约 3373.98 MiB）。默认只制作 768 MiB初始 ext4 镜像，首次启动使用在线 resize2fs 扩展至现有 rootfs 分区。服务确认 GPT 名、文件系统 UUID、实际挂载的根设备及容量后才执行；不修改 GPT，也不覆盖 aboot/modemst/fsg/fsc。没有独立 modem FAT 分区，请保留旧系统固件并私下补入。B10 实机已通过 SSH 补入同机 WCNSS/MBA/modem 固件后验证 Wi-Fi、HCI 和 QMI modem 枚举；实体 SIM 注册仍待测试。首次扩容比较使用 findmnt raw 输出，避免 MAJ:MIN 尾随空格造成误判。无 MBA/modem 固件时跳过 rmtfs，避免反复超时重启。

已修复一次实机 GPT 备份表不同步：该机 eMMC 为 3,909,091,328 字节（逻辑扇区 512 字节）；主、备 GPT 各自 header/entry CRC 正确，但主 header 的 alternate LBA 为 7,569,407，实际磁盘末 LBA 为 7,634,943，备 GPT 的 rootfs 结束位置比正在使用的主表大 32 MiB。先在本机备份主 GPT、实际盘尾及旧盘尾并核对现运行内核读出的各分区边界、UUID，然后仅以主表重建备分区项（四个扇区）、修正备/主 header 及 CRC，last usable 统一为实际盘尾减 33。未修改 PMBR、分区数据，14 个分区边界及 UUID 保持不变；CRC 和读回校验均通过。这是该机单次修复记录，CI/rootfs 不执行任何 GPT 写入，不发布该机 GUID 或 GPT 二进制，不可直接照搬至其他磁盘。

## 产物

- `boot.img`：实机确认 initramfs 方式可进入 Debian。Android v0（LK1ST boot 偏移 0），page 2048、kernel 0x80080000、ramdisk 0x82000000、tags 0x81e00000，同版内核 + 精简 gzip initramfs，使用本次生成 ext4 的 root=UUID。旧 b8/b9 的 `boot-initramfs.img` 对应此方式。
- `boot-direct.img`：备用无 initramfs 直启，使用 `root=PARTLABEL=rootfs rootfstype=ext4 rootwait`；此路径未在 JZ03 通过实机启动，优先 boot.img。若实际 GPT 没有该 PARTLABEL，可在本地使用产物中的 `make-debian-boot.py Image.gz-dtb initrd.img <image-info.txt中的rootfs_uuid> boot-local.img --direct-partuuid <原机根分区PARTUUID>`，不上传设备专属 UUID。
- `boot-probe.img`：仅供 `fastboot boot boot-probe.img` 临时测试的只读 BusyBox initr…3224 tokens truncated…6f；两者均失败则恢复备份，不盲刷。新 LK1ST 已验证可启动，无需重复刷 aboot。若绿灯常亮且 USB 网卡可 ping、但 SSH/ADB 无法连接，可临时 `fastboot boot boot-usb-rescue.img`，从 COM 串口提取服务日志。
4. Windows PC USB 应枚举 RNDIS 网卡、自动 DHCP，IP 为 192.168.77.x。先用 `adb devices`、`adb shell id` 验证 uid=0。若未在镜像离线预设密码，执行 `adb shell passwd root` 并设置两次密码，然后尝试 `ssh root@192.168.77.1`。如 Windows ADB 接口没有驱动，在设备管理器仅为 ADB 接口安装 WinUSB，保留 RNDIS 网卡。如自动 DHCP 不工作可在 USB 网卡手工配置 192.168.77.2/24，不要设置影响主网卡的默认网关。首次启动扩容后用 `df -h /` 查看容量，`journalctl -u jz03-grow-rootfs` 查看扩容结果。失败时其余启动服务不会依赖它，可检查原因后 `systemctl restart jz03-grow-rootfs`（仅在上述安全校验通过时执行）。检查 `uname -r`、`check-device`、`check-cellular`、`mmcli -L`、`nmcli device status`。系统成功进入 Debian userspace 后绿灯常亮，若此时 USB 无枚举，重点查 gadget、ADB 及 RNDIS；若无法启动或 USB 无法枚举，请保留串口/引导日志；不建议立即刷 boot。
5. 当前 JZ03 GPT 无独立 modem FAT。下载 raw zstd 并解压后，使用 `sudo bash inject-firmware.sh rootfs.ext4.img /path/to/own/firmware` 将自己的原厂 MBA/modem 或原系统 WCNSS 固件补入（例如解压原厂固件提取包后指向 firmware 子目录；保留原设备 Wi-Fi 校准文件，只在私有镜像操作）。修改后按上文重新生成 sparse（或刷修改后的 raw），而不是原始 sparse。也可通过启动后的 ADB 私下补入 /usr/lib/firmware（不动 NV），检查 `journalctl -u jz03-stock-firmware -u rmtfs -u ModemManager`。不自动开启 eSIM。需要 Wi-Fi 板级 NV/校准只能使用自己设备的已知适配文件，不使用别的型号数据。

## CI

分支 main 推送相关文件时触发；可通过修改/提交配置重新构建。构建使用 GitHub 托管 arm64 runner/native Debian trixie 容器生成 rootfs，前置 x86_64 job 编译固定 JZ03 4g 内核。最终产物经过 SHA256、Android boot 双模式测试、几何校验、ext4 e2fsck、实际分配块比对和非零陈旧空闲块模拟测试；未执行硬件测试。镜像源依据 [阿里云 Debian 镜像](https://developer.aliyun.com/mirror/debian/) 与 [Debian Security 镜像](https://developer.aliyun.com/mirror/debian-security/)。

本地构建入口：`sudo bash scripts/build-debian13.sh /path/to/kernel-artifact /path/to/empty-out`（原生 arm64、Debian trixie、安装 debootstrap、debian-archive-keyring、e2fsprogs、zstd、python3、openssh-client、util-linux、android-sdk-libsparse-utils、busybox-static、cpio）。ROOTFS_PARTLABEL 默认 rootfs，BOOT_PARTITION_MIB 默认 64；实际 GPT 信息优先。ROOTFS_MIB 默认 768（范围 768–3373；需要容纳实际软件包）。可通过环境 SSH_PUBLIC_KEY 传入单个公钥。公共 CI 镜像不附带密码或密码哈希。下载、解压后，在 Linux/WSL 上执行 `sudo bash set-root-password.sh rootfs.ext4.img`，按提示输入密码两次，再刷入私有镜像。此操作在本机离线进行；不要分享修改后的镜像。也可等启动后通过 `adb shell passwd root` 设置密码。稳定使用时应更换强密码并关闭 USB root ADB。

