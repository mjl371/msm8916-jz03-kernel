# JZ03 Debian 13 ARM64 4G 镜像（USB root 调试版）

在当前 linux-7.4 分支的 JZ03 4G (实体 SIM) 适配上重新编译内核、构建全新 Debian 13 trixie ARM64 最小系统，而不是升级/复制旧 OpenStick 系统。内核变更后仍须实机验证。此分支的 CI 不会操作任何真实设备。

## 实测 GPT

新 LK1ST 已确认可用。现有 eMMC 3909091328 bytes：boot 64 MiB，rootfs（mmcblk0p14，GPT 名 rootfs）3537878528 bytes（约 3373.98 MiB）。默认只制作 1024 MiB（1 GiB）初始 ext4 镜像，首次启动使用在线 resize2fs 扩展至现有 rootfs 分区。服务确认 GPT 名、文件系统 UUID、实际挂载的根设备及容量后才执行；不修改 GPT，也不覆盖 aboot/modemst/fsg/fsc。没有独立 modem FAT 分区，请保留旧系统固件并私下补入。

## 产物

- `boot.img`：首选 LK1ST（boot 偏移 0）的 Android v0，page 2048、kernel 0x80080000、ramdisk 0x82000000、tags 0x81e00000。直接使用 `root=PARTLABEL=rootfs rootfstype=ext4 rootwait`（分区名可在 Action 修改），不带 initramfs；eMMC/ext4/GPT/相关时钟引脚驱动必须内置。
- `boot-initramfs.img`：备用同版内核 + 精简 gzip initramfs，通过 root=UUID 定位本次 ext4。两者仅选其一。若实际 GPT 没有该 PARTLABEL，可在本地使用产物中的 `make-debian-boot.py Image.gz-dtb initrd.img <image-info.txt中的rootfs_uuid> boot-local.img --direct-partuuid <原机根分区PARTUUID>`，不上传设备专属 UUID。
- `boot-probe.img`：仅供 `fastboot boot boot-probe.img` 临时测试的只读 BusyBox initramfs；不绑定 USB、不挂载或写入 eMMC，持续绿灯闪烁意味着新 kernel/DTB 已运行；红灯不变且无闪烁则仍需串口进一步定位。
- `rootfs.sparse.img`：可直接给 Fastboot 的 Android sparse 镜像；按 ext4 的真实分配位图生成 RAW（含已分配的零数据）及 DONT_CARE（仅未分配块），不使用 FILL，避免旧 LK 对大段零填充进行大量 4 KiB 写入。CI 独立展开、比较所有已分配块，模拟未分配块残留非零旧数据后再次执行 e2fsck；未分配块不要求与原镜像逐字节相同。不需 WSL 解压。请先确认逻辑容量。
- `rootfs.ext4.img.zst`：压缩后的原始 ext4 **分区**镜像，默认 1024 MiB 未压缩；不是整盘镜像、没有 GPT/aboot/modem/NV 数据。解压后与 boot.img 配套使用。
- `kernel-release.txt`、`build-info.txt`、`kernel.config`、`packages.tsv`、`image-info.txt`、`SHA256SUMS`，以及 SSH 公钥注入脚本。源码在构建产物对应的 Git commit。

## 内置配置

- Debian 13 trixie，systemd、NetworkManager、BlueZ、ModemManager、rmtfs、QRTR、QMI 工具、OpenSSH、Wi-Fi/USB/视频/按键诊断工具；不安装 Debian 通用内核以免错用。
- APT 采用 deb822 格式，阿里云三组：trixie、trixie-updates、trixie-security；main contrib non-free non-free-firmware，Debian archive keyring 保持签名校验。海外 CI 构建期间使用 Debian 官方源，最终镜像使用阿里云 HTTPS 源。
- 首次启动 USB RNDIS + DHCP（192.168.77.1/24）。优先支持实体 SIM，保留 GPIO6/7/8、GPIO21、GPIO121 和最新 4G DT 配置。仅通过 /dev/disk/by-partlabel/modem 只读挂载现有原厂 FAT 分区，导入明确白名单的 mba/modem/wcnss 固件到新 rootfs，未包含设备专有固件或 NV。rmtfs 采用已有的只读模式；若固件缺失、分区不匹配或 Wi-Fi NV 缺少，按现有原机固件恢复。未保证蜂窝、Wi-Fi 或蓝牙已正常工作；不自动连接蜂窝/扫描基站或切卡。
- 调试版使用同一个 gadget 提供 RNDIS + USB FunctionFS ADB root shell；ADB 不需要额外授权，仅用于可信的物理 USB 连接，默认不启用 TCP ADB。若 ADB 无法启动，尝试回退至 RNDIS。SSH 密码登录限制于 USB 管理地址 192.168.77.1 与 192.168.77.0/24；其他网络仅公钥。公开产物的 root 密码锁定，必须在下载后用本地工具设置密码，也可以首次通过 USB ADB 设置。每台设备首次启动重新生成 SSH host keys 和 machine-id。不要在生产或不可信 USB 主机上使用调试版。

## 准备与安装（必须先备份）

1. 备份当前可启动的 boot 与 rootfs 到 PC，确认可恢复。**先确认分区实际容量**，例如原机执行 `lsblk -b -o NAME,SIZE,TYPE,PARTLABEL,FSTYPE`；fastboot 下检查 `fastboot getvar partition-size:rootfs`、`fastboot getvar partition-size:boot`。旧根分区若只有 512 MiB，1024 MiB 镜像不能直接使用，不要删分区或强行刷。可修改 CI 的 ROOTFS_MIB（最小 768 MiB，必须容纳所有文件和余量）、或在完整备份后另行规划分区。
2. 在 Linux/WSL 中安装 zstd、openssl/openssh-client、e2fsprogs、util-linux，解压与校验（SSH 公钥为可选恢复方式）：
   ```
   sha256sum -c SHA256SUMS
   zstd -d rootfs.ext4.img.zst
   ssh-keygen -t ed25519
   sudo bash inject-ssh-key.sh rootfs.ext4.img ~/.ssh/id_ed25519.pub
   ```
   若已有公钥，使用自己的现有 .pub 文件；绝不能使用私钥。若已使用本地密码预配置工具或只打算使用 USB ADB，可以跳过公钥注入，但建议保留公钥作为备用恢复方式。注入后 ext4 文件内容变化属于正常，原压缩文件校验仍有效。若 WSL 不支持 loop mount，改用 Linux 主机。
3. rootfs 镜像写入会覆盖原 Debian，只有已备份完整且确认容量和分区名称正确后，由用户自行在恢复环境写入。保留 aboot、modem、modemst、fsg、fsc、persist 等原始分区。已有 fastboot 根分区名确认为 rootfs 时可用 `fastboot -S 128M flash rootfs rootfs.ext4.img`（按 bootloader 支持，可分块传输；若失败立即停止，不改变其他分区）。对于未经离线修改的镜像也可用 `fastboot -S 64M flash rootfs rootfs.sparse.img`，与 raw 二选一；若离线改过密码、公钥或固件，原始 sparse 不再对应；优先在 Linux/WSL 重新生成兼容 sparse：`e2fsck -fn rootfs.ext4.img && python3 ext4-to-sparse.py rootfs.ext4.img rootfs-local.sparse.img`，再刷 rootfs-local.sparse.img。也可刷已修改的 raw，但 fastboot 可能重新生成 FILL。先尝试 `fastboot boot boot.img`，确认可恢复后才考虑持久化 boot。若首选直启失败，可先 `fastboot boot boot-probe.img` 独立检测内核（绿灯每秒交替亮灭，无 USB 属正常），长按复位或断电退出；然后尝试 `fastboot boot boot-initramfs.img`（仅与同一 rootfs 配对），保存串口/LED/USB 枚举信息；两者均失败则恢复备份，不盲刷。新 LK1ST 已验证可启动，无需重复刷 aboot。
4. Windows PC USB 应枚举 RNDIS 网卡、自动 DHCP，IP 为 192.168.77.x。先用 `adb devices`、`adb shell id` 验证 uid=0。若未在镜像离线预设密码，执行 `adb shell passwd root` 并设置两次密码，然后尝试 `ssh root@192.168.77.1`。如 Windows ADB 接口没有驱动，在设备管理器仅为 ADB 接口安装 WinUSB，保留 RNDIS 网卡。如自动 DHCP 不工作可在 USB 网卡手工配置 192.168.77.2/24，不要设置影响主网卡的默认网关。首次启动扩容后用 `df -h /` 查看容量，`journalctl -u jz03-grow-rootfs` 查看扩容结果。失败时其余启动服务不会依赖它，可检查原因后 `systemctl restart jz03-grow-rootfs`（仅在上述安全校验通过时执行）。检查 `uname -r`、`check-device`、`check-cellular`、`mmcli -L`、`nmcli device status`。系统成功进入 Debian userspace 后绿灯常亮，若此时 USB 无枚举，重点查 gadget、ADB 及 RNDIS；若无法启动或 USB 无法枚举，请保留串口/引导日志；不建议立即刷 boot。
5. 当前 JZ03 GPT 无独立 modem FAT。下载 raw zstd 并解压后，使用 `sudo bash inject-firmware.sh rootfs.ext4.img /path/to/own/firmware` 将自己的原厂 MBA/modem 或原系统 WCNSS 固件补入（例如解压原厂固件提取包后指向 firmware 子目录；保留原设备 Wi-Fi 校准文件，只在私有镜像操作）。修改后按上文重新生成 sparse（或刷修改后的 raw），而不是原始 sparse。也可通过启动后的 ADB 私下补入 /usr/lib/firmware（不动 NV），检查 `journalctl -u jz03-stock-firmware -u rmtfs -u ModemManager`。不自动开启 eSIM。需要 Wi-Fi 板级 NV/校准只能使用自己设备的已知适配文件，不使用别的型号数据。

## CI

分支 main 推送相关文件时触发；可通过修改/提交配置重新构建。构建使用 GitHub 托管 arm64 runner/native Debian trixie 容器生成 rootfs，前置 x86_64 job 编译固定 JZ03 4g 内核。最终产物经过 SHA256、Android boot 双模式测试、几何校验、ext4 e2fsck、实际分配块比对和非零陈旧空闲块模拟测试；未执行硬件测试。镜像源依据 [阿里云 Debian 镜像](https://developer.aliyun.com/mirror/debian/) 与 [Debian Security 镜像](https://developer.aliyun.com/mirror/debian-security/)。

本地构建入口：`sudo bash scripts/build-debian13.sh /path/to/kernel-artifact /path/to/empty-out`（原生 arm64、Debian trixie、安装 debootstrap、debian-archive-keyring、e2fsprogs、zstd、python3、openssh-client、util-linux、android-sdk-libsparse-utils、busybox-static、cpio）。ROOTFS_PARTLABEL 默认 rootfs，BOOT_PARTITION_MIB 默认 64；实际 GPT 信息优先。ROOTFS_MIB 默认 1024（范围 768–3373；需要容纳实际软件包）。可通过环境 SSH_PUBLIC_KEY 传入单个公钥。公共 CI 镜像不附带密码或密码哈希。下载、解压后，在 Linux/WSL 上执行 `sudo bash set-root-password.sh rootfs.ext4.img`，按提示输入密码两次，再刷入私有镜像。此操作在本机离线进行；不要分享修改后的镜像。也可等启动后通过 `adb shell passwd root` 设置密码。稳定使用时应更换强密码并关闭 USB root ADB。

