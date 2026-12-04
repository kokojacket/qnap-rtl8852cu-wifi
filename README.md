# 威联通 QTS 上的 RTL8852CU USB Wi‑Fi 驱动

让 QTS 5.2.x 认出并使用基于 **Realtek RTL8852CU / RTL8832CU** 芯片的 USB Wi‑Fi 6/6E 网卡（USB ID `0bda:c832`）：控制台“网络与虚拟交换机 → Wi‑Fi”页面能看到网卡、能连接 Wi‑Fi，开机自动加载。

QTS 本身没有带这类芯片的驱动。插上后控制台只会显示“没有可用的 USB/PCIe Wi‑Fi 设备”。

> **AI agents:** if a user asked you to install this driver on their NAS, read [AGENTS.md](AGENTS.md) ([raw](https://raw.githubusercontent.com/kokojacket/qnap-rtl8852cu-wifi/main/AGENTS.md)) first and follow it. Never load the module unless `sh install.sh check` allows it.

> **English summary.** A hand-built out-of-tree driver ([morrownr/rtl8852cu-20251113](https://github.com/morrownr/rtl8852cu-20251113), Realtek v1.19.22) for QNAP QTS 5.2.x (kernel `5.10.60-qnap`), built against QNAP's GPL kernel source, plus scripts to verify the build, load it at boot, and register `wlan0` with QTS's NetworkService so the adapter shows up in the QTS UI. The prebuilt `module/8852cu.ko` was verified on one exact kernel (TS-464C2 / X86_JASPERLAKE, QTS 5.2.4 build 20250321); `install.sh check` decides whether it fits yours. Other kernels must rebuild using `build-scripts/`. Use at your own risk.

## 让 AI 帮你安装

如果你在用能执行命令的 AI 工具（Claude Code、Codex 等），并且它能通过 SSH 连到你的 NAS，可以直接把这句话发给它：

```text
帮我给我的威联通安装这个驱动：https://github.com/kokojacket/qnap-rtl8852cu-wifi
```

AI 会按 [AGENTS.md](AGENTS.md) 来做：先检查型号、固件、内核和网卡是否匹配，不匹配就停下；匹配才安装、登记到 QTS。设置开机自动加载、重启、卸载这类操作都会先问你。

准备工作：

- 在 QTS 打开 SSH：控制台 → 网络和文件服务 → Telnet/SSH → 允许 SSH 连接。最好给 AI 用的电脑配置好 SSH 密钥登录。
- **不要把 NAS 密码或 Wi‑Fi 密码发给 AI。** Wi‑Fi 密码最后由你自己在 QTS 的 Wi‑Fi 页面输入。
- AI 不能直接执行命令也没关系，它会把命令一段段给你，你在 NAS 上执行后把输出贴回去。

## ⚠️ 先确认你的机器能不能直接用

最简单的办法是在 NAS 上运行 `sh install.sh check`（只读，不改任何东西），看最后一行 `VERDICT=`：

- `COMPATIBLE`：和作者的机器内核完全一致，可以直接安装。
- `ABI_MATCH`：固件版本不同，但内核版本相同，并且 `cfg80211`、`mac80211`、`usbnet`、`mt76-usb`、`8021q` 这五个系统自带模块和作者机器上的逐字节相同，说明内核配置、网络/无线/USB 相关的头文件都没变。大概率能用，但没在这个版本上实际测过，安装时要加 `--accept-abi-match`。
- `KERNEL_MISMATCH`：不能用预编译模块，请自己编译（见下文）。
- 其他结果：没插网卡、不是 root 等，按提示处理。

预编译的 `module/8852cu.ko` **是在下面这台机器上编译和验证的**：

| 项目 | 值 |
|---|---|
| 型号 | TS-464C2（Celeron N5095） |
| 平台 | `X86_JASPERLAKE` |
| 固件 | QTS 5.2.4.3079 build 20250321 |
| `uname -r` | `5.10.60-qnap` |
| `uname -v` | `#1 SMP Fri Mar 21 01:07:02 CST 2025` |
| 网卡 | `0bda:c832` |

也可以手动检查这几项：

```sh
uname -r; uname -v
grep -m1 Platform /etc/platform.conf
for d in /sys/bus/usb/devices/*; do [ -f $d/idVendor ] && echo "$(cat $d/idVendor):$(cat $d/idProduct) $(cat $d/product 2>/dev/null)"; done
```

- **全部一致**：可以直接用预编译模块，按下面的“安装”来做。
- **任何一项不一致**（其他型号、其他平台、其他固件版本）：先用 `install.sh check` 看是不是 `ABI_MATCH`。不是的话**不要加载预编译模块**。加载和内核不匹配的模块可能让 NAS 死机。请按“给其他型号自己编译”重新编译。
- **网卡 ID 是 `0bda:1a2b`**：这是网卡刚插上时伪装成的光驱模式，QTS 自带的 udev 规则会自动把它切换成网卡模式，稍等一下再看就会变成 `0bda:c832`。
- 驱动源码还列了别的设备 ID（见驱动仓库里的 [supported-device-IDs](https://github.com/morrownr/rtl8852cu-20251113/blob/main/supported-device-IDs)），但这里只测过 `0bda:c832`。

## 效果

- 驱动加载后生成 `wlan0`，能扫描 2.4G/5G 网络。
- 控制台 Wi‑Fi 页面显示为“USB Wi‑Fi”，可以直接在页面里选网络、输密码连接，连上后 DHCP 正常拿到 IP。
- 开机自动加载，并自动连接已保存的网络（实际重启验证过）。
- 插在 USB 3 口上时自动切换到 USB 3.0 模式（5 Gbps）。这类网卡通电后默认是 USB 2.0 模式（480 Mbps），要驱动加载时主动切换。见下文“USB 3.0 模式”。
- 2.4G/5G 合并成一个名字的 Wi‑Fi（双频合一），会自动优先连 5 GHz。作者实测 5 GHz、160 MHz、Wi‑Fi 6，协商速率 2402 Mbps。见下文“5 GHz 优先”。
- 不支持 6GHz（需要 5.15 以上内核，QTS 5.2 是 5.10）。

## 安装（使用预编译模块）

以下命令都以 admin 身份在 NAS 上执行。

### 用 install.sh（推荐）

```sh
# 1. 把仓库下载到数据卷（NAS 连不上 GitHub 的话，在电脑上下载 ZIP 再拷过去）
V=$(/sbin/getcfg SHARE_DEF defVolMP -f /etc/config/def_share.info)
mkdir -p "$V/rtl8852cu-src" && cd "$V/rtl8852cu-src"
curl -fsSL https://github.com/kokojacket/qnap-rtl8852cu-wifi/archive/refs/heads/main.tar.gz | tar xzf -
cd qnap-rtl8852cu-wifi-main

# 2. 检查（只读）
sh install.sh check

# 3. 安装：复制到 $V/rtl8852cu-wifi/、加载驱动、登记到 QTS
sh install.sh install            # ABI_MATCH 时用：sh install.sh install --accept-abi-match

# 4. 开机自动加载：往配置分区的 autorun.sh 里加一段带标记的代码，原有内容保留
sh install.sh autoload enable

# 5. 查看状态
sh install.sh status
```

装好后，关掉“网络与虚拟交换机”窗口再打开，进 Wi‑Fi 页面选网络、输密码。

如果 QTS 没开“运行用户自定义启动脚本（autorun.sh）”，第 4 步会报 `AUTORUN_SETTING_OFF`。可以在控制台的硬件设置里打开，或者加 `--allow-autorun-setting` 让脚本打开。

所有会改动系统的命令都可以先加 `DRYRUN=1` 试运行，例如 `DRYRUN=1 sh install.sh autoload enable`。

### 手动安装

路径以 `/share/CACHEDEV1_DATA/rtl8852cu-build` 为例。如果你的数据卷不叫 `CACHEDEV1_DATA`，请同时修改 `load-8852cu.sh` 里的 `W=` 和 `autorun.sh` 里的 `L=`。

1. **放文件**：把本仓库的 `module/8852cu.ko`、`nas-scripts/load-8852cu.sh`、`nas-scripts/autorun.sh` 复制到 `/share/CACHEDEV1_DATA/rtl8852cu-build/`，然后核对 md5：
   ```sh
   cd /share/CACHEDEV1_DATA/rtl8852cu-build
   md5sum 8852cu.ko   # 应为 342b0afc05d02141d3714f5939945577
   ```
2. **试运行**（只打印要做的事，不改动系统）：
   ```sh
   DRYRUN=1 sh load-8852cu.sh
   ```
   如果输出 `kernel changed ... NOT loading`，说明你的内核和预编译模块不匹配，请停下，改为自己编译。
3. **实际加载**：
   ```sh
   sh load-8852cu.sh
   tail logs/boot-load.log
   ```
   看到 `insmod 8852cu ok`、`new_wlan_config: {"data":null,"error":0}` 就成功了。关掉“网络与虚拟交换机”窗口再打开，进 Wi‑Fi 页面连接你的网络。
4. **开机自动加载**：
   - 先确认 QTS 允许运行 `autorun.sh`：执行 `getcfg Misc Autorun` 应该输出 `TRUE`。如果不是，在控制台的硬件设置里打开“运行用户自定义启动脚本（autorun.sh）”这一项（不同版本的位置和名称略有差异）。
   - 把 `nas-scripts/autorun.sh` 放到配置分区：
     ```sh
     mount -t ext2 $(/sbin/hal_app --get_boot_pd port_id=0)6 /tmp/config
     ls -l /tmp/config/autorun.sh   # 如果已有 autorun.sh，不要覆盖，把本仓库那段追加进去
     cp autorun.sh /tmp/config/autorun.sh && chmod +x /tmp/config/autorun.sh
     umount /tmp/config
     ```
   - `autorun.sh` 只会在后台启动 `load-8852cu.sh`，然后立即返回，不会拖慢开机。加载脚本会等数据卷挂载、网卡出现后再加载驱动。每次开机的结果记录在 `logs/boot-load.log`。

## 卸载

用 install.sh 安装的：

```sh
sh install.sh uninstall            # 去掉开机钩子和 QTS 里的“USB Wi-Fi”；加 --purge 同时删除安装目录
```

手动安装的：

```sh
# 1. 关闭开机加载（如果 autorun.sh 里还有别的内容，只删本仓库那段）
mount -t ext2 $(/sbin/hal_app --get_boot_pd port_id=0)6 /tmp/config && rm /tmp/config/autorun.sh; umount /tmp/config
# 2. 从 QTS 里去掉“USB Wi-Fi”
/usr/local/sbin/qsh NetworkService.wlan.sta.remove ifname=wlan0
```

然后重启 NAS，驱动就不会再加载。也可以不重启，直接 `ip link set wlan0 down; rmmod 8852cu` 卸载，但作者没测过这个驱动的在线卸载，重启是更稳妥的做法。

## 安全机制

`load-8852cu.sh` 每次加载前都会核对 `uname -r` 和 `uname -v`。**升级 QTS 后内核一变，脚本就拒绝加载**，只在日志里记一条。Wi‑Fi 会暂时消失，但不会因为模块不匹配让 NAS 死机，也不会开机就反复重启。

升级后下载本仓库最新版，重新运行 `sh install.sh check`：结果是 `COMPATIBLE` 或 `ABI_MATCH` 就重新 `install`（`install.sh` 会把加载脚本锁定到当前内核）；结果是 `KERNEL_MISMATCH` 就只能按下一节重新编译，再修改脚本里的 `EXPECT_VER`。

## 给其他型号自己编译

思路：在 NAS 上用 Container Station 的 Docker 搭一个 Debian 11（gcc 10）的编译环境，对照威联通公开的 GPL 内核源码编译驱动。编译出模块后，先用同样的环境编译 NAS 上原有的 `8021q.ko`、`cfg80211.ko`，和原版对比，确认结构布局一致后再加载。

`build-scripts/` 里是作者实际用过的脚本，使用时放在工作目录的根下。它们假设工作目录是 `/share/CACHEDEV1_DATA/rtl8852cu-build`，在容器里挂载为 `/build`，目录结构如下：

```
dl/      下载的源码包
src/rtl8852cu-20251113-main/   驱动源码
kernel/linux-5.10/             威联通内核树
logs/
```

1. **下载源码**
   - 威联通 GPL 内核源码：[SourceForge qosgpl](https://sourceforge.net/projects/qosgpl/files/QNAP%20NAS%20GPL%20Source/)，选和你固件最接近的版本。作者用的是 `QTS 5.2.3/QTS_Kernel_5.2.3.20250218.{0,1}.tar.gz`。两个文件是一个压缩包切成的两段，要按顺序拼起来解压。要用 GNU tar（在容器里执行），NAS 自带的 busybox tar 不行：
     ```sh
     cd /build && mkdir -p kernel
     cat dl/QTS_Kernel_*.0.tar.gz dl/QTS_Kernel_*.1.tar.gz | tar xzf - -C kernel --strip-components=2 GPL_QTS/src/linux-5.10
     ```
   - 驱动源码：[morrownr/rtl8852cu-20251113](https://github.com/morrownr/rtl8852cu-20251113)，作者用的是提交 `fcb70aac55585a8e63c72da4e6d24c39d7494307`。
2. **编译环境**：`mkenv.sh` 用 Debian 11 镜像装好 gcc、make、libelf-dev 等，提交为镜像 `rtlbuild/env:1`。
3. **准备内核树**：`prep.sh`。最终配置 = `QNAP/x86_64.cfg` 为基础，用平台文件覆盖，再 `make olddefconfig`，最后 `make modules_prepare`。
   - 平台名用 `grep Platform /etc/platform.conf` 查，把脚本里的 `X86_JASPERLAKE` 换成你的。
   - 可以先用 `cmpcfg.sh` 验证拼配置的方法：源码包里留有威联通为 TS-X55U（X86_PARKER）编译时生成的配置，可以拿来对照。
4. **威联通的额外宏**：`kcflags.env`。威联通编译时会额外注入一组 `-DQNAP…` 宏，以及几个在 Kconfig 里没有定义的 `CONFIG_QND_*` 宏。其中 `CONFIG_QND_KSMBD` 会改动 `struct address_space` 的布局。`qnd.sh` 能列出头文件里用到的这类宏。是否需要定义，看 NAS 的 `/lib/modules/$(uname -r)/` 里有没有对应模块，例如有 `ksmbd.ko` 就说明开了 `CONFIG_QND_KSMBD`。
5. **对比验证**：`verify.sh` 用同样的配置和宏编译 `8021q`、`cfg80211`，和 NAS 原版比较 `struct module` 大小、vermagic、导出符号。`build.sh` 开头还会比较 `cfg80211` 引用的符号和模块参数。全部一致再继续。代码段大小因编译器版本不同略有差异，属正常。
6. **编译驱动**：`build.sh`，参数为 `KSRC=<内核树> KVER=5.10.60-qnap`。
7. **离线检查**：`check.sh`、`check2.sh`，检查 vermagic、设备 ID，以及驱动需要的内核符号是否都能找到。
8. **加载和登记**：同“安装”第 2–4 步。记得改 `load-8852cu.sh` 里的 `EXPECT_REL`、`EXPECT_VER`。

运行容器的示例（`kcflags.env` 由脚本自己读取）：

```sh
D=/share/CACHEDEV1_DATA/.qpkg/container-station/bin/docker
W=/share/CACHEDEV1_DATA/rtl8852cu-build
$D run --rm -v $W:/build -v /lib/modules:/nasmods:ro rtlbuild/env:1 /build/verify.sh
```

`logs/` 里是作者那台机器上各步骤的实际输出，可以对照参考。`config.jasper.final` 是最终使用的内核配置。

### 国内网络的提示

- NAS 直连 SourceForge、Docker Hub 很慢或不通，可以在电脑上下载好再拷到 NAS。Docker 镜像可以直接从 registry 下载 `debian:bullseye` 的镜像层，再用 `docker import` 导入。
- apt 主仓库用清华源。Debian 11 的长期支持已经结束，`bullseye-security` 只剩 `archive.debian.org` 有，需要加 `-o Acquire::Check-Valid-Until=false`。
- Debian 官方镜像带的 `/etc/apt/apt.conf.d/docker-clean` 每次 `apt-get update` 都会清空下载缓存。手动放进缓存的包会被删掉，要先把这个文件清空。
- QTS 的 shell 是 busybox，没有 `nohup`、`pkill`，`grep` 也不支持 `--exclude-dir`。后台任务可以用 `setsid`（见 `bg.sh`）。

## 原理

- **为什么控制台看不到**：QTS 靠 `/lib/udev/rules.d/50-udev.rules` 里的 USB ID 白名单识别 Wi‑Fi 网卡。命中后，`/etc/init.d/udev_run.sh` 调用 `wireless_modules.sh` 加载驱动，再执行 `connect_wireless`，把网卡登记到 QTS 的 NetworkService。`0bda:c832` 不在白名单里，所以要自己登记：
  ```sh
  /sbin/hal_dev_pos --scan_wifi
  ifconfig wlan0 up
  /usr/local/sbin/qsh NetworkService.api.new_wlan_config ifname=wlan0   # 重复调用不会产生重复条目
  /usr/local/sbin/qsh NetworkService.wlan.sta.autoconnect ifname=wlan0
  ```
  登记后 `/etc/config/nm.conf` 里会多出一个 `device_type = wlan` 的接口。
- **为什么不用完全相同的编译器也能加载**：这个内核没开 `CONFIG_MODVERSIONS` 和模块签名，vermagic 只有 `5.10.60-qnap SMP mod_unload`。只要配置和头文件一致，结构体布局就一致。编译器从 gcc 4.9 换成 gcc 10 只会影响生成的代码，不影响布局。正因为没有版本校验，内核不会替你拦下不匹配的模块，所以加载前一定要做第 5 步的对比验证。

## USB 3.0 模式

加载脚本 `load-8852cu.sh` 开头有一个设置 `USB_MODE`：

| 值 | 效果 |
|---|---|
| `auto`（默认） | 网卡所在的口有 USB 3 线路（系统里能查到这个口对应的 USB 3 端口）就切换，否则保持 USB 2.0 |
| `1` | 不管检测结果，都试着切换一次 |
| `0` | 不切换，一直用 USB 2.0 |

- 切换发生在加载驱动的那一刻：网卡会从 USB 上断开，几秒后以 USB 3.0 重新连上。内核日志里先是 `USB disconnect`，然后是 `new SuperSpeed … USB device`。
- 每次加载最多切换一次。如果 USB 3.0 没连上，网卡会以 USB 2.0 回来，不会反复切换。
- 加载后热插拔网卡，网卡会以 USB 2.0 工作，重启后恢复。
- 普通重启时 USB 口不断电，网卡会保持 USB 3.0，开机加载时就不用再切换。只有断电后开机或重新插拔，网卡才从 USB 2.0 开始。
- 用 `sh install.sh status` 的 `ADAPTER_USB=` 可以看到当前速度。
- 驱动作者提到，个别网卡在 USB 3.2 Gen 2（10 Gbps）口上不稳定。如果切换后 Wi‑Fi 不稳定，把 `USB_MODE` 改成 `0`，然后关机再开机（或重新插拔网卡）。普通重启不行，网卡会保持 USB 3.0。用 `install.sh` 重新安装时会保留这个设置。
- 网卡连的是 2.4 GHz 网络时，USB 2.0 本来就不是主要瓶颈；连 5 GHz 才能明显体现 USB 3.0 的好处。

## 5 GHz 优先

路由器把 2.4G 和 5G 合并成一个名字（双频合一）时，手机和电脑一般会自动优先连 5 GHz。这个网卡做不到：驱动报给系统的信号强度是错的（每个网络都在 -150 dBm 左右），QTS 的 `wpa_supplicant` 分不出哪个更好，只能随便挑一个，很可能挑到 2.4 GHz，之后也不会自己换过去。

所以加载脚本会在后台启动一个小程序（`load-8852cu.sh band-watch`），学手机的做法，只在连接时做判断：

- **每次 Wi‑Fi 连上时**（开机、路由器重启、断线重连、在 QTS 里重新连接）：如果连的是 2.4 GHz，而同名网络有 5 GHz，就切过去。切换时 Wi‑Fi 会断开 2 秒左右。
- **连上 5 分钟后再看一次**：路由器重启时 2.4 GHz 往往比 5 GHz 先起来，这一步会在 5 GHz 起来后切过去。
- **其余时间什么都不做**：每 10 秒读一次连接状态，不扫描，不影响 Wi‑Fi。
- **防止来回切**：5 GHz 连不上，或者切过去 10 分钟内又掉回 2.4 GHz，就留在 2.4 GHz，30 分钟内不再尝试。
- 只处理同名的网络。2.4G 和 5G 用了不同名字的话，直接在 QTS 里选 5G 那个就行。

加载脚本开头的设置 `PREFER_5G`：`1`（默认）开启，`0` 关闭。改完重新运行 `sh install.sh install` 立即生效，以后重装也会保留这个设置。下面两种情况建议关掉：

- 你就想连 2.4 GHz。
- NAS 离路由器很远，5 GHz 能连上但比 2.4 GHz 还慢。程序拿不到真实信号强度，判断不了这种情况。

看实际频段：`sh install.sh status` 里的 `WIFI_BAND=`（例如 `5 GHz, channel 48, 160MHz`）和 `BAND_WATCH=running`。每次切换都会在 `logs/boot-load.log` 里留一行 `5G:` 开头的记录。

## 已知问题

- QTS 的 Wi‑Fi 信息窗口会把协议显示成 `802.11 b/g/n`，实际连的是 Wi‑Fi 6（802.11ax）。频段以 `sh install.sh status` 里的 `WIFI_BAND=` 为准。

- 每次连接 Wi‑Fi，内核日志都会出现一条 cfg80211 警告（`net/wireless/sme.c:757`，`__cfg80211_connect_result`）。不会崩溃，连接正常，`wpa_supplicant` 状态是 `COMPLETED`。但 `iw dev wlan0 link` 会显示“Not connected”，`wpa_cli signal_poll` 返回的信号和速率是无效值，控制台显示的信号强度可能不准。原因是这个厂商驱动配上 QTS 用的 `wpa_supplicant -D wext`。
- 没有 6GHz。
- 驱动编译时 Makefile 里的 `bc` 会报几行 `illegal character`。版本变量只用在“是否等于 1”的判断里，对 5.10 没有影响。
- 只用 Wi‑Fi、拔掉网线开机的情况，作者还没测过。

## 免责声明

这是非官方的第三方驱动，与威联通（QNAP）和瑞昱（Realtek）无关。往 NAS 内核里加载第三方模块有让系统崩溃、数据损坏的风险，请先备份重要数据，风险自负。

## 致谢与许可

- 驱动：Realtek 官方 Linux 驱动 v1.19.22，由 [morrownr](https://github.com/morrownr/rtl8852cu-20251113) 整理维护，GPL-2.0。`module/8852cu.ko` 由该仓库提交 `fcb70aac55585a8e63c72da4e6d24c39d7494307` 未经修改编译而成。
- 内核源码：威联通公开的 [QTS GPL 源码](https://sourceforge.net/projects/qosgpl/)（QTS 5.2.3）。
- 本仓库的脚本和文档同样以 GPL-2.0 发布，见 [LICENSE](LICENSE)。
