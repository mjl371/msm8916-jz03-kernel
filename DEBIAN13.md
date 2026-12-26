# JZ03 V20 Debian 13 ARM64 4G 镜像（USB root 调试版）

在当前 linux-7.4 分支的 JZ03 4G (实体 SIM) 适配上重新编译内核、构建全新 Debian 13 trixie ARM64 最小系统，而不是升级/复制旧 OpenStick 系统。内核变更后仍须实机验证。此分支的 CI 不会操作任何真实设备。

## 产物

- `boot.img`：Android boot v0（page 2048、kernel 0x80080000、ramdisk 0x82000000、tags 0x81e00000），使用本次编译的 Image.gz + 单个 JZ03 DTB、本次 rootfs 内同版模块生成的 gzip initramfs、root=UUID 指向本次 ext4 文件系统。不包含用户原机启动参数或私有标识。
- `rootfs.ext4.img.zst`：压缩后的原始 ext4 **分区**镜像，默认 1536 MiB 未压缩；不是整盘镜像、没有 GPT/aboot/modem/NV 数据。解压后与 boot.img 配套使用。
- `kernel-release.txt`、`build-info.txt`、`kernel.config`、`packages.tsv`、`image-info.txt`、`SHA256SUMS`，以及 SSH 公钥注入脚本。源码在构建产物对应的 Git commit。

## 内置配置

- Debian 13 trixie，systemd、NetworkManager、BlueZ、ModemManager、rmtfs、QRTR、QMI 工具、OpenSSH、Wi-Fi/USB/视频/按键诊断工具；不安装 Debian 通用内核以免错用。
- APT 采用 deb822 格式，阿里云三组：trixie、trixie-updates、trixie-security；main contrib non-free non-free-firmware，Debian archive keyring 保持签名校验。海外 CI 构建期间使用 Debian 官方源，最终镜像使用阿里云 HTTPS 源。
- 首次启动 USB RNDIS + DHCP（192.168.77.1/24）。优先支持实体 SIM，保留 GPIO6/7/8、GPIO21、GPIO121 和最新 4G DT 配置。仅通过 /dev/disk/by-partlabel/modem 只读挂载现有原厂 FAT 分区，导入明确白名单的 mba/modem/wcnss 固件到新 rootfs，未包含设备专有固件或 NV。rmtfs 采用已有的只读模式；若固件缺失、分区不匹配或 Wi-Fi NV 缺少，按现有原机固件恢复。未保证蜂窝、Wi-Fi 或蓝牙已正常工作；不自动连接蜂窝/扫描基站或切卡。
- 调试版使用同一个 gadget 提供 RNDIS + USB FunctionFS ADB root shell；ADB 不需要额外授权，仅用于可信的物理 USB 连接，默认不启用 TCP ADB。若 ADB 无法启动，尝试回退至 RNDIS。SSH 密码登录限制于 USB 管理地址 192.168.77.1 与 192.168.77.0/24；其他网络仅公钥。未提供受保护的 JZ03_ROOT_PASSWORD_HASH Secret 时 root 密码仍锁定，可首次通过 USB ADB 设置。每台设备首次启动重新生成 SSH host keys 和 machine-id。不要在生产或不可信 USB 主机上使用调试版。

## 准备与安装（必须先备份）

1. 备份当前可启动的 boot 与 rootfs 到 PC，确认可恢复。**先确认分区实际容量**，例如原机执行 `lsblk -b -o NAME,SIZE,TYPE,PARTLABEL,FSTYPE`；fastboot 下检查 `fastboot getvar partition-size:rootfs`、`fastboot getvar partition-size:boot`。旧根分区若只有 512 MiB，1536 MiB 镜像不能直接使用，不要删分区或强行刷。可修改 CI 的 ROOTFS_MIB（最小 768 MiB，必须容纳所有文件和余量）、或在完整备份后另行规划分区。
2. 在 Linux/WSL 中安装 zstd、openssl/openssh-client、e2fsprogs、util-linux，解压与校验（SSH 公钥为可选恢复方式）：
   ```
   sha256sum -c SHA256SUMS
   zstd -d rootfs.ext4.img.zst
   ssh-keygen -t ed25519
   sudo bash inject-ssh-key.sh rootfs.ext4.img ~/.ssh/id_ed25519.pub
   ```
   若已有公钥，使用自己的现有 .pub 文件；绝不能使用私钥。若已通过 Secret 预设密码或只打算使用 USB ADB，可以跳过公钥注入，但建议保留公钥作为备用恢复方式。注入后 ext4 文件内容变化属于正常，原压缩文件校验仍有效。若 WSL 不支持 loop mount，改用 Linux 主机。
3. rootfs 镜像写入会覆盖原 Debian，只有已备份完整且确认容量和分区名称正确后，由用户自行在恢复环境写入。保留 aboot、modem、modemst、fsg、fsc、persist 等原始分区。已有 fastboot 根分区名确认为 rootfs 时可用 `fastboot -S 128M flash rootfs rootfs.ext4.img`（按 bootloader 支持，可分块传输；若失败立即停止，不改变其他分区）。先尝试 `fastboot boot boot.img`，确认可恢复后才考虑持久化 boot。若临时启动不支持或启动失败，用备份恢复，不盲刷。
4. Windows PC USB 应枚举 RNDIS 网卡、自动 DHCP，IP 为 192.168.77.x。先用 `adb devices`、`adb shell id` 验证 uid=0。若未通过 Secret 预设密码，执行 `adb shell passwd root` 并设置两次密码，然后尝试 `ssh root@192.168.77.1`。如 Windows ADB 接口没有驱动，在设备管理器仅为 ADB 接口安装 WinUSB，保留 RNDIS 网卡。如自动 DHCP 不工作可在 USB 网卡手工配置 192.168.77.2/24，不要设置影响主网卡的默认网关。检查 `uname -r`、`check-device`、`check-cellular`、`mmcli -L`、`nmcli device status`。若无法启动或 USB 无法枚举，请保留串口/引导日志；不建议立即刷 boot。
5. 如果原厂 modem FAT 缺失或原机已使用其他固件，用户可将自己 JZ03 原厂固件按名恢复到 /usr/lib/firmware（只替换匹配文件，不动 NV），检查 `journalctl -u jz03-stock-firmware -u rmtfs -u ModemManager`。不自动开启 eSIM。需要 Wi-Fi 板级 NV/校准只能使用自己设备的已知适配文件，不使用别的型号数据。

## CI

分支 debian13-jz03-debug 推送相关文件时触发；可通过修改/提交配置重新构建。构建使用 GitHub 托管 arm64 runner/native Debian trixie 容器生成 rootfs，前置 x86_64 job 编译固定 JZ03 4g 内核。最终产物经过 SHA256、Android boot 几何校验和 ext4 e2fsck 检验；未执行硬件测试。镜像源依据 [阿里云 Debian 镜像](https://developer.aliyun.com/mirror/debian/) 与 [Debian Security 镜像](https://developer.aliyun.com/mirror/debian-security/)。

本地构建入口：`sudo bash scripts/build-debian13.sh /path/to/kernel-artifact /path/to/empty-out`（原生 arm64、Debian trixie、安装 debootstrap、debian-archive-keyring、e2fsprogs、zstd、python3、openssh-client、util-linux）。ROOTFS_MIB 默认 1536。可通过环境 SSH_PUBLIC_KEY 传入单个公钥；可选 ROOT_PASSWORD_HASH 为 SHA-512 crypt 哈希。若需要构建时预设 root 密码，用 Linux/WSL 的 `openssl passwd -6` 交互生成 SHA-512 crypt 哈希，在 GitHub 仓库 Settings → Secrets and variables → Actions 新建名为 `JZ03_ROOT_PASSWORD_HASH` 的 repository secret，再触发该分支构建。不要提交密码或哈希到 Git。注意公开 Actions 镜像中的密码哈希可被下载，弱密码只能用于短期测试。稳定使用时应更换强密码并关闭 USB root ADB。
