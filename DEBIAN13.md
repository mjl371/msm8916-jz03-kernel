# JZ03 Debian 13 ARM64 4G 镜像（USB root 调试版）

基于 JZ03 4G (实体 SIM) 适配重新编译内核（默认同时构建 6.18 和 7.4 系列最新稳定标签的 4G 镜像，可选单个系列或精确版本）、构建全新 Debian 13 trixie ARM64 最小系统，而不是升级/复制旧 OpenStick 系统。内核变更后仍须实机验证。此分支的 CI 不会操作任何真实设备。

## 实测 GPT

新 LK1ST 已确认可用。现有 eMMC 3909091328 bytes：boot 64 MiB，rootfs（mmcblk0p14，GPT 名 rootfs）3537878528 bytes（约 3373.98 MiB）。默认只制作 768 MiB初始 ext4 镜像，首次启动使用在线 resize2fs 扩展至现有 rootfs 分区。服务确认 GPT 名、文件系统 UUID、实际挂载的根设备及容量后才执行；不修改 GPT，也不覆盖 aboot/modemst/fsg/fsc。没有独立 modem FAT 分区，请保留旧系统固件并私下补入。B10 实机已通过 SSH 补入同机 WCNSS/MBA/modem 固件后验证 Wi-Fi、HCI 和 QMI modem 枚举；实体 SIM 注册仍待测试。首次扩容比较使用 findmnt raw 输出，避免 MAJ:MIN 尾随空格造成误判。无 MBA/modem 固件时跳过 rmtfs，避免反复超时重启。

已修复一次实机 GPT 备份表不同步：该机 eMMC 为 3,909,091,328 字节（逻辑扇区 512 字节）；主、备 GPT 各自 header/entry CRC 正确，但主 header 的 alternate LBA 为 7,569,407，实际磁盘末 LBA 为 7,634,943，备 GPT 的 rootfs 结束位置比正在使用的主表大 32 MiB。先在本机备份主 GPT、实际盘尾及旧盘尾并核对现运行内核读出的各分区边界、UUID，然后仅以主表重建备分区项（四个扇区）、修正备/主 header 及 CRC，last usable 统一为实际盘尾减 33。未修改 PMBR、分区数据，14 个分区边界及 UUID 保持不变；CRC 和读回校验均通过。这是该机单次修复记录，CI/rootfs 不执行任何 GPT 写入，不发布该机 GUID 或 GPT 二进制，不可直接照搬至其他磁盘。

## 产物

- `boot.img`：实机确认 initramfs 方式可进入 Debian。Android v0（LK1ST boot 偏移 0），page 2048、kernel 0x80080000、ramdisk 0x82000000、tags 0x81e00000，同版内核 + 精简 gzip initramfs，使用本次生成 ext4 的 root=UUID。旧 b8/b9 的 `boot-initramfs.img` 对应此方式。
- `boot-direct.img`：备用无 initramfs 直启，使用 `root=PARTLABEL=rootfs rootfstype=ext4 rootwait`；此路径未在 JZ03 通过实机启动，优先 boot.img。若实际 GPT 没有该 PARTLABEL，可在本地使用产物中的 `make-debian-boot.py Image.gz-dtb initrd.img <image-info.txt中的rootfs_uuid> boot-local.img --direct-partuuid <原机根分区PARTUUID>`，不上传设备专属 UUID。
- `boot-probe.img`：仅供 `fastboot boot boot-probe.img` 临时测试的只读 BusyBox initramfs；不绑定 USB、不挂载或写入 eMMC，持续绿灯闪烁意味着新 kernel/DTB 已运行；红灯不变且无闪烁则仍需串口进一步定位。
- `boot-usb-rescue.img`：临时只读救援，物理 USB CDC ACM 串口输出安装系统的日志并提供 rescue shell；只匹配本次 rootfs UUID，不启用网络、不回放 ext4 journal。用 PuTTY Serial 115200 连接 COM 端口。**只能临时 fastboot boot，不能刷入 boot 分区。**
- `rootfs.sparse.img`：可直接给 Fastboot 的 Android sparse 镜像；按 ext4 的真实分配位图生成 RAW（含已分配的零数据）及 DONT_CARE（仅未分配块），不使用 FILL，避免旧 LK 对大段零填充进行大量 4 KiB 写入。CI 独立展开、比较所有已分配块，模拟未分配块残留非零旧数据后再次执行 e2fsck；未分配块不要求与原镜像逐字节相同。不需 WSL 解压。请先确认逻辑容量。
- `rootfs.ext4.img.zst`：压缩后的原始 ext4 **分区**镜像，默认 768 MiB 未压缩；不是整盘镜像、没有 GPT/aboot/modem/NV 数据。解压后与 boot.img 配套使用。
- `kernel-release.txt`、`build-info.txt`、`kernel.config`、`packages.tsv`、`packages-installed.tsv`、`packages-manual.txt`、`venus-firmware.txt`、`firmware-qcom-soc.copyright`、`image-info.txt`、`SHA256SUMS`，以及 SSH 公钥注入脚本。源码在构建产物对应的 Git commit。

**默认 zip** 为 Fastboot 包（仅 sparse 系统镜像、配套 boot、探针与元数据），开启 ZIP 压缩；**raw zip** 为可选离线注入固件/公钥/密码包（仅 raw zstd、配套 boot 与离线打包工具）。无需同时下载。两包各有自己的 SHA256SUMS。

## 内置配置

- Debian 13 trixie，systemd、systemd-timesyncd、tzdata、NetworkManager、BlueZ、wireless-regdb（官方无线电规则数据库）、ModemManager、rmtfs、QRTR、QMI 工具、OpenSSH、Wi-Fi/USB/视频/按键诊断工具；不安装 Debian 通用内核以免错用。
- 已启用内核 NF_TABLES、NF_TABLES_INET（含 IPv4/IPv6）。b8 实机日志证实缺少 inet 支持导致防火墙启动失败并连带 SSH/ADB 不启动；仍保留失败时拒绝开启调试访问安全策略，不绕过防火墙。
- B10 实机确认 NetworkManager 的 shared Wi-Fi/USB 创建 `nm-shared` nftables 转发规则时，`reject` 表达式因内核 CONFIG_NFT_REJECT 未启用而返回 ENOENT。此次补齐 NFT_REJECT core 与 IPv4/IPv6/inet 模块及 NF_REJECT_IPV4/6，同时编入 NetworkManager 会探测的 FTP/IRC/SIP/TFTP/PPTP/H.323 conntrack/NAT helpers（按需模块，不配置自动 helper 绑定；普通 NAT 不依赖这些协议 helper）。CI 在 olddefconfig 后严格核对 config，并核实实际安装的 .ko 文件；不会绕过防火墙。
- B14 实机发现 Debian 默认规则库由 `benh@debian.org` 签名，上游内核仅信任随源码提供的证书。镜像构建时使用 `update-alternatives --set regulatory.db /lib/firmware/regulatory.db-upstream` 同步选择数据库及配套签名；内核显式要求签名并启用上游证书。CI 使用该内核实际源码提交导出的 `regdb-trusted-certs.pem` 验证实际 PKCS#7 签名，证书不匹配直接构建失败，不关闭签名校验。
- dpkg 精简 firmware-qcom-soc，保留 APQ8016/MSM8916、Venus 1.8 和 Adreno 3xx 相关文件、版权文档，不装无关的新型号 SoC 固件；不把 APQ8016 的 modem 固件当作 JZ03 原厂对应固件。若需要其他固件可移除 `/etc/dpkg/dpkg.cfg.d/90-jz03-firmware` 后重装该包。
- APT 采用 deb822 格式，阿里云三组：trixie、trixie-updates、trixie-security；main contrib non-free non-free-firmware，Debian archive keyring 保持签名校验。海外 CI 构建期间使用 Debian 官方源，最终镜像使用阿里云 HTTPS 源。
- 首次启动 USB RNDIS + DHCP（192.168.68.1/24）。优先支持实体 SIM，保留 GPIO6/7/8、GPIO21、GPIO121 和最新 4G DT 配置。仅通过 /dev/disk/by-partlabel/modem 只读挂载现有原厂 FAT 分区，导入明确白名单的 mba/modem/wcnss 固件到新 rootfs，未包含设备专有固件或 NV。rmtfs 采用已有的只读模式；若固件缺失、分区不匹配或 Wi-Fi NV 缺少，按现有原机固件恢复。未保证蜂窝、Wi-Fi 或蓝牙已正常工作；不自动连接蜂窝/扫描基站或切卡。
- 调试版使用同一个 gadget 提供 RNDIS + USB FunctionFS ADB root shell；ADB 不需要额外授权，仅用于可信的物理 USB 连接，默认不启用 TCP ADB。若 ADB 无法启动，尝试回退至 RNDIS。SSH 密码登录限制于 USB 管理地址 192.168.68.1 与 192.168.68.0/24；其他网络仅公钥。公开产物的 root 密码锁定，必须在下载后用本地工具设置密码，也可以首次通过 USB ADB 设置。每台设备首次启动重新生成 SSH host keys 和 machine-id。不要在生产或不可信 USB 主机上使用调试版。

## Debian 构建、软件包与实际清单

Actions 先编译所选版本的 JZ03 4G 内核，再由 ARM64 原生 runner 的 Debian trixie 容器运行 `scripts/build-debian13.sh`。构建入口执行 `debootstrap --arch=arm64 --variant=minbase`，安装下表明确指定的软件包（APT 保持签名认证，禁用 recommends），自动解析并安装所需依赖。默认 768 MiB ext4，首次开机按原有 GPT 容量扩展；不含桌面环境或通用 Debian 内核。

| 用途 | 明确安装的软件包（不含自动依赖） |
| --- | --- |
| 基础系统、存储、引导 | debootstrap minbase、ca-certificates、systemd-sysv、systemd-timesyncd、tzdata、udev、dbus、kmod、initramfs-tools、e2fsprogs、dosfstools、sudo |
| 网络和管理 | openssh-server、iproute2、iputils-ping、network-manager、dnsmasq-base、nftables、curl |
| 无线及蜂窝 | bluez、iw、wireless-regdb、wpasupplicant、rfkill、modemmanager、libqmi-utils、qrtr-tools、rmtfs |
| USB、视频、按键及固件 | adbd、usbutils、evtest、v4l-utils、firmware-qcom-soc（仅保留板级相关路径） |
| 常用工具 | nano、vim-tiny、jq、wget、tcpdump、iperf3、htop、lsof、ca-certificates、rsync、unzip、zstd |

本次工具包扩充使用 B20 的真实 dpkg 状态和 Debian trixie ARM64 源模拟安装（2026-12-29，禁用 recommends）：新增 19 个包、升级 libzstd1，额外占用约 19.6 MB（18.7 MiB），软件下载约 6.1 MB。ca-certificates 已存在。初始 ext4 仍为 768 MiB；实际压缩 ZIP 大小以 Actions 为准。iperf3 默认不启动后台服务，需要测速时手动运行。

每次构建产生的 **实际清单** 随两个 ZIP 分发，而不是把可变 Debian 版本号写死到 README：

- `packages.tsv`：兼容的包名、版本清单。
- `packages-installed.tsv`：从完成构建的 rootfs 的 dpkg 数据库提取，包含全部实际安装包（包括依赖）的包名、架构、版本和 Installed-Size（KiB，dpkg 元数据，不等于镜像实际占用，尤其精简固件后）。
- `packages-manual.txt`：APT 标记为手动安装的实际包；包括初始系统包。
- `venus-firmware.txt`：Venus 固件来源、版本、路径和 SHA-256；`firmware-qcom-soc.copyright` 保留 Debian 包的原始版权说明。均纳入 SHA256SUMS 校验。

在已启动的 Debian 中查看实际运行系统（可能已与 CI 产物不同）：

```bash
dpkg-query -W -f='${db:Status-Abbrev}\t${binary:Package}\t${Architecture}\t${Version}\t${Installed-Size}\n' | awk -F '\t' '$1 ~ /^ii/'
apt-mark showmanual
df -h /
```

## Qualcomm Venus 1.8 编解码固件

两个内核系列的 MSM8916 Venus 驱动（`drivers/media/platform/qcom/venus/core.c` 中 `msm8916_res.fwname`）均加载 `qcom/venus-1.8/venus.mbn`，镜像路径为 `/usr/lib/firmware/qcom/venus-1.8/venus.mbn`（`/lib/firmware` 在 usrmerge 系统指向该处）。

构建从签名验证的 Debian trixie [firmware-qcom-soc](https://packages.debian.org/trixie/firmware-qcom-soc) non-free-firmware 软件包获取原文件，而非提取其他设备的 Android 固件。该文件对应上游 [linux-firmware 20250410 标签](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/tree/qcom/venus-1.8/venus.mbn?h=20250410) 的 VIDEO.VE.1.8-00109（992,976 bytes）；[WHENCE](https://kernel.googlesource.com/pub/scm/linux/kernel/git/firmware/linux-firmware.git/+/refs/tags/20250211/WHENCE) 标记此文件可再分发，须遵守 LICENSE.qcom 与 qcom/NOTICE.txt。保留发行包版权说明，不将板卡私有固件或 NV 提交仓库。

- SHA-256：`f2089a12976b5c798a13742ff5bfea76521f114623c584052426ab0a5dc0870c`。构建校验包安装后的实际文件，再从完成的 ext4 镜像提取复核。若上游变更，需重新审查，而非跳过校验。
- 不额外通过外网下载固件到生产设备；若现有系统缺少该文件，可重新安装 Debian 软件包（注意磁盘空间与精简策略），或从本次验证通过的镜像提取对应文件。

实机验证（有固件不等于硬件编解码已工作）：

```bash
sha256sum /usr/lib/firmware/qcom/venus-1.8/venus.mbn
sudo dmesg | grep -iE 'venus|firmware'
v4l2-ctl --list-devices
# 根据实际 Venus 解码/编码设备节点分别查看能力：
v4l2-ctl -d /dev/video0 --all
v4l2-ctl -d /dev/video0 --list-formats-out
v4l2-ctl -d /dev/video0 --list-formats
```

设备树、IOMMU、时钟、电源域、DMA 与 V4L2 M2M 均需实机验证。未安装 FFmpeg 或 GStreamer；仅凭 `/dev/video*` 枚举不能证明视频实际解码成功。

## 默认 Wi-Fi 热点

首次启动 NetworkManager 自动启动 `jz03-hotspot`（SSID **JZ03**，2.4 GHz 信道 6，WPA2-PSK/CCMP，默认密码 **JZ038916**）；网关 10.77.0.1/24，shared 模式自动提供 DHCP/NAT。USB RNDIS 独立使用 192.168.68.1/24。Wi-Fi 端 SSH 仍仅允许公钥认证，TCP ADB 保持禁用。**默认密码是公开初始化密码，不是保密凭据；首次启动后应改为自己的强密码。历史 B20/B23 仍是开放热点。**

需要修改默认热点密码时（从 USB SSH/ADB 连接执行，避免 Wi-Fi 断开影响管理）：

```sh
nmcli con mod jz03-hotspot wifi-sec.psk "<至少8位自己的密码>"
nmcli con down jz03-hotspot
nmcli con up jz03-hotspot
```

需要将 Wi-Fi 改为客户端模式时（同一无线芯片不能保证 AP 与 STA 共存），先保留 USB 管理连接，从 USB SSH 或 ADB 执行：

```bash
nmcli con mod jz03-hotspot connection.autoconnect no
nmcli con down jz03-hotspot
nmcli dev wifi list
# nmcli --ask dev wifi connect "<SSID>"
# 切回热点：
# nmcli con mod jz03-hotspot connection.autoconnect yes
# nmcli con up jz03-hotspot
```

镜像打包时通过 Debian 自带 nmcli 离线生成连接，核对最终 ext4 配置及 Wi-Fi SSH 登录规则；实机启动仍要求 WCNSS 与板级校准文件可用。

## 时区与 NTP 时间同步

当前构建显式安装 `tzdata`、`systemd-timesyncd`（`wireless-regdb` 原已安装，继续保留内核签名校验）。默认时区 `Asia/Shanghai`（UTC+8），`/etc/localtime` 指向实际时区文件。开机自动运行 timesyncd，配置位于 `/etc/systemd/timesyncd.conf.d/90-jz03-aliyun.conf`。

- NTP：`ntp.aliyun.com`、`ntp1.aliyun.com`、`ntp2.aliyun.com`。
- 备用：`ntp3.aliyun.com`、`ntp4.aliyun.com`、`ntp5.aliyun.com`。
- 来源：[阿里云公网 NTP 域名说明](https://help.aliyun.com/zh/ecs/user-guide/alibaba-cloud-ntp-server/)；同步需有 DNS 和 UDP 123 出站网络，不在构建容器中启动服务或调整宿主时钟。

启动后连接互联网，再检查：

```sh
timedatectl
timedatectl timesync-status
systemctl status systemd-timesyncd
journalctl -u systemd-timesyncd -b
```

## shared 网络规则验证（新内核实机）
 
升级新 boot 和同版模块后，用 check-only 事务验证 IPv4、IPv6 及 inet 的 reject 表达式；不写入实际防火墙规则。三次均须成功，再测试 NetworkManager 的 shared Wi-Fi/USB DHCP、转发及 NAT：

```bash
for family in ip ip6 inet; do
  sudo nft -c -f - <<EOF
add table $family jz03_reject_test
add chain $family jz03_reject_test forward { type filter hook forward priority filter; policy accept; }
add rule $family jz03_reject_test forward reject
delete table $family jz03_reject_test
EOF
done
```

如失败，保留 `uname -r`、`zcat /proc/config.gz | grep -E 'CONFIG_(NFT_REJECT|NF_REJECT)' `、`modprobe -n -v nft_reject_ipv4` 和 `journalctl -u NetworkManager` 输出。不要禁用 firewall 作为修复。

<a id="release-install"></a>

## 准备与安装（必须先备份）

1. 备份当前可启动的 boot 与 rootfs 到 PC，确认可恢复。**先确认分区实际容量**，例如原机执行 `lsblk -b -o NAME,SIZE,TYPE,PARTLABEL,FSTYPE`；fastboot 下检查 `fastboot getvar partition-size:rootfs`、`fastboot getvar partition-size:boot`。旧根分区若只有 512 MiB，768 MiB 镜像不能直接使用，不要删分区或强行刷。可修改 CI 的 ROOTFS_MIB（最小 768 MiB，必须容纳所有文件和余量）、或在完整备份后另行规划分区。
2. 在 Linux/WSL 中安装 zstd、openssl/openssh-client、e2fsprogs、util-linux，解压与校验（SSH 公钥为可选恢复方式）：
   ```
   sha256sum -c SHA256SUMS
   zstd -d rootfs.ext4.img.zst
   ssh-keygen -t ed25519
   sudo bash inject-ssh-key.sh rootfs.ext4.img ~/.ssh/id_ed25519.pub
   ```
   若已有公钥，使用自己的现有 .pub 文件；绝不能使用私钥。若已使用本地密码预配置工具或只打算使用 USB ADB，可以跳过公钥注入，但建议保留公钥作为备用恢复方式。注入后 ext4 文件内容变化属于正常，原压缩文件校验仍有效。若 WSL 不支持 loop mount，改用 Linux 主机。
3. rootfs 镜像写入会覆盖原 Debian，只有已备份完整且确认容量和分区名称正确后，由用户自行在恢复环境写入。保留 aboot、modem、modemst、fsg、fsc、persist 等原始分区。已有 fastboot 根分区名确认为 rootfs 时可用 `fastboot -S 128M flash rootfs rootfs.ext4.img`（按 bootloader 支持，可分块传输；若失败立即停止，不改变其他分区）。对于未经离线修改的镜像也可用 `fastboot -S 64M flash rootfs rootfs.sparse.img`，与 raw 二选一；若离线改过密码、公钥或固件，原始 sparse 不再对应；优先在 Linux/WSL 重新生成兼容 sparse：`e2fsck -fn rootfs.ext4.img && python3 ext4-to-sparse.py rootfs.ext4.img rootfs-local.sparse.img`，再刷 rootfs-local.sparse.img。也可刷已修改的 raw，但 fastboot 可能重新生成 FILL。先尝试 `fastboot boot boot.img`，确认可恢复后才考虑持久化 boot。若首选直启失败，可先 `fastboot boot boot-probe.img` 独立检测内核（绿灯每秒交替亮灭，无 USB 属正常），长按复位或断电退出；然后尝试备用 `fastboot boot boot-direct.img`（仅与同一 rootfs 配对），保存串口/LED/USB 枚举信息；两者均失败则恢复备份，不盲刷。新 LK1ST 已验证可启动，无需重复刷 aboot。若绿灯常亮且 USB 网卡可 ping、但 SSH/ADB 无法连接，可临时 `fastboot boot boot-usb-rescue.img`，从 COM 串口提取服务日志。
4. Windows PC USB 应枚举 RNDIS 网卡、自动 DHCP，IP 为 192.168.68.x。先用 `adb devices`、`adb shell id` 验证 uid=0。若未在镜像离线预设密码，执行 `adb shell passwd root` 并设置两次密码，然后尝试 `ssh root@192.168.68.1`。如 Windows ADB 接口没有驱动，在设备管理器仅为 ADB 接口安装 WinUSB，保留 RNDIS 网卡。如自动 DHCP 不工作可在 USB 网卡手工配置 192.168.68.2/24，不要设置影响主网卡的默认网关。首次启动扩容后用 `df -h /` 查看容量，`journalctl -u jz03-grow-rootfs` 查看扩容结果。失败时其余启动服务不会依赖它，可检查原因后 `systemctl restart jz03-grow-rootfs`（仅在上述安全校验通过时执行）。检查 `uname -r`、`check-device`、`check-cellular`、`mmcli -L`、`nmcli device status`。系统成功进入 Debian userspace 后绿灯常亮，若此时 USB 无枚举，重点查 gadget、ADB 及 RNDIS；若无法启动或 USB 无法枚举，请保留串口/引导日志；不建议立即刷 boot。
5. 当前 JZ03 GPT 无独立 modem FAT。下载 raw zstd 并解压后，使用 `sudo bash inject-firmware.sh rootfs.ext4.img /path/to/own/firmware` 补入本机 MBA/modem、Wi-Fi 校准文件及可选的原厂 WCNSS 回退文件（例如解压原厂固件提取包后指向 firmware 子目录；保留原设备 Wi-Fi 校准文件，只在私有镜像操作）。修改后按上文重新生成 sparse（或刷修改后的 raw），而不是原始 sparse。也可通过启动后的 ADB 私下补入 /usr/lib/firmware（不动 NV），检查 `journalctl -u jz03-stock-firmware -u rmtfs -u ModemManager`。不自动开启 eSIM。需要 Wi-Fi 板级 NV/校准只能使用自己设备的已知适配文件，不使用别的型号数据。

## CI

分支 main 推送相关文件时触发；也可在 Actions 手动运行。kernel_version 留空默认同时构建 6.18 和 7.4 最新稳定标签（均为 4g），可选 6.18、7.4 或准确三段式版本（如 6.18.0、7.4.0）；产物名称含实际内核版本与构建号。可通过修改/提交配置重新构建。每个系列独立生成匹配的内核包、debug ZIP、raw ZIP，不跨版本复用 initramfs 或模块。构建使用 GitHub 托管 arm64 runner/native Debian trixie 容器生成 rootfs，前置 x86_64 job 解析并编译选定版本的 JZ03 4g 内核。最终产物经过 SHA256、Android boot 双模式测试、几何校验、ext4 e2fsck、实际分配块比对和非零陈旧空闲块模拟测试；未执行硬件测试。镜像源依据 [阿里云 Debian 镜像](https://developer.aliyun.com/mirror/debian/) 与 [Debian Security 镜像](https://developer.aliyun.com/mirror/debian-security/)。

本地构建入口：`sudo bash scripts/build-debian13.sh /path/to/kernel-artifact /path/to/empty-out`（原生 arm64、Debian trixie、安装 debootstrap、debian-archive-keyring、e2fsprogs、zstd、python3、openssh-client、util-linux、android-sdk-libsparse-utils、busybox-static、cpio、openssl、ca-certificates）。ROOTFS_PARTLABEL 默认 rootfs，BOOT_PARTITION_MIB 默认 64；实际 GPT 信息优先。ROOTFS_MIB 默认 768（范围 768–3373；需要容纳实际软件包）。可通过环境 SSH_PUBLIC_KEY 传入单个公钥。公共 CI 镜像不附带密码或密码哈希。下载、解压后，在 Linux/WSL 上执行 `sudo bash set-root-password.sh rootfs.ext4.img`，按提示输入密码两次，再刷入私有镜像。此操作在本机离线进行；不要分享修改后的镜像。也可等启动后通过 `adb shell passwd root` 设置密码。稳定使用时应更换强密码并关闭 USB root ADB。


<a id="release-firmware"></a>

## Release B20：保留和私下导入原机固件

[Release 下载页](https://github.com/mjl371/msm8916-jz03-kernel/releases/tag/jz03-2026.12.29) 中 debug 与 raw 是同一 Debian 13 B20 系统，不是调试版与正式版的区别。debug 为 Fastboot sparse，raw 为 zstd 压缩的 ext4，二者均配有对应的 `boot.img`。维护者确认 B20 实机可运行；不同设备的安全启动、校准、实际 LTE 与视频编解码仍应自行验收。

已内置：WCNSS APQ8016 2.x（`/usr/lib/firmware/updates/wcnss.mdt`）、Venus 1.8、签名 regulatory.db。基带运行需要同一设备的 MBA/完整 modem 分片与持久 NV；Wi-Fi 需要同一设备的 WLAN NV（路径见下）。先在 PC 上从本人原系统或原厂镜像备份中整理一个私有目录，结构示例：

```text
firmware/
  mba.mbn
  modem.mdt
  modem.b00 ... modem.bXX   # 全部存在的配套片段，不是字面文件名
  wcnss.mdt                 # 可选：原厂 WCNSS 完整回退组
  wcnss.b00 ... wcnss.bXX
  wlan/prima/
    WCNSS_qcom_wlan_nv.bin
    WCNSS_cfg.dat           # 如原设备存在
    WCNSS_qcom_cfg.ini      # 如原设备存在
```

原系统通常在 `/usr/lib/firmware` 或 `/lib/firmware`（usrmerge 时为同处）。若从自己的 Android 备份提取，Linux 上将 modem FAT 使用 `mount -o loop,ro,nodev,nosuid,noexec modem.img /mnt/jz03-modem` 挂载；如有 persist ext4 备份，使用 `mount -o loop,ro,noload,nodev,nosuid,noexec persist.img /mnt/jz03-persist`。先创建挂载点，核对实际格式、逐个寻找上述文件，复制到私有目录，完成后卸载。不要将 modemst/fsg/fsc 混作 modem 可执行固件，也不要从其他型号复制校准数据。保留来源、文件名和各文件 SHA-256。

推荐在 Linux/WSL 中使用 raw ZIP（需要 loop mount 支持）：

```sh
# 进入解压后的 raw 包目录，先核验未修改的原始产物
sha256sum -c SHA256SUMS
zstd -d rootfs.ext4.img.zst
sudo bash inject-firmware.sh rootfs.ext4.img /path/to/private/firmware
# 可选：为 Wi-Fi/USB SSH 注入自己的公钥
# sudo bash inject-ssh-key.sh rootfs.ext4.img ~/.ssh/id_ed25519.pub
e2fsck -fn rootfs.ext4.img
python3 ext4-to-sparse.py rootfs.ext4.img rootfs-local.sparse.img
sha256sum rootfs.ext4.img rootfs-local.sparse.img
```

修改后的 rootfs 与原 Release 校验值不同是正常现象，原 ZIP 的 SHA-256 校验仍须先通过。用 `fastboot -S 64M flash rootfs rootfs-local.sparse.img` 替代原始 sparse，再用同一个 B20 `boot.img` 临时启动，通过后才固化 boot。若没有 raw 注入环境，也可在原始 debug 镜像启动后经本地 USB ADB 私下补齐上述路径并重启。不要把任何含私有固件、私钥、密码、校准或设备标识的修改镜像上传公开 Release。

## WCNSS

构建脚本从 Debian 包提取 `qcom/apq8016/wcnss.mbn`，以完整 ELF 安装到 `/usr/lib/firmware/updates/wcnss.mdt`。SHA-256 为 `8ca8f772198c85be50da4914f11982ff79e43abbcbc79283726d0208dbdc64c1`，不匹配时停止构建。内核优先查找 updates，离线注入和启动时导入的原厂分片仍保留在上一级目录。请保留本机的 `wlan/prima/WCNSS_qcom_wlan_nv.bin`，不要替换为开发板的 NV。

启动后用 `sudo dmesg | grep -E 'CRM version|coex_interface|modem is now up'` 检查版本及基带恢复情况。预期 CRM 为 `CNSS-PR-2-0-1-2-c1-00074`。若基带恢复后仍无法联网，先用 `mmcli -L` 和 `mmcli -m any` 检查识别及注册状态。

如需回退，先确认 `/usr/lib/firmware/` 中有完整的原机 `wcnss.mdt` 和匹配的 `wcnss.bXX` 分片，再将 `/usr/lib/firmware/updates/wcnss.mdt` 改名为 `wcnss.mdt.disabled` 并重启。恢复文件名并重启即可重新启用新版。此方法适用于本流程生成的镜像，另设的 `firmware_class.path` 优先级更高。
