# 24.10.7 ImageBuilder 出包仓

基于 **ImageBuilder** 出 OpenWrt / ImmortalWrt 24.10.7 固件：不编译整棵源码树，只拼包 + 铺覆盖层，一次出包几分钟。

## 这个仓库里有什么

| 路径 | 作用 |
|---|---|
| `VERSION` | 本仓固件版本号（如 `1.0.1`）。**每次改动都 +1 小版本**，随当次改动一起提交 |
| `packages.txt` | 要装的包清单，一行一个；`-xxx` 表示从默认包里剔除 |
| `thirdparty.txt` | 第三方包登记表（包名 + 直链 + 可选处理方式），CI 下载后并进本地包仓库 |
| `pkg/<包名>/` | 现场打包用的元数据：`control` 与 `data/`，供只提供裸二进制/压缩包的第三方项目打成 ipk |
| `files/` | 覆盖层，原样铺进镜像根目录（首启脚本、配置、主题资源都放这里） |
| `.github/workflows/imagebuilder.yml` | CI：取本仓镜像的 ImageBuilder 与本地 feed → 校验 → 离线拼包 → 发固定 Release |
| `scripts/dl-asset.sh` | 资产下载函数（公开库走 `releases/download` 直连；私有库/需要鉴权时回落 API + octet-stream），workflow 里 `source` 后用 |
| `scripts/build-local.sh` | 同一个流程的本地版，先在本机验包清单 |
| `scripts/ipk-normalize.py` | gzip-tar 形式的 ipk 转标准 ar；`--index` 生成 Packages 索引；`--pack` 把 `pkg/` 打成 ipk |

## 版本号规则

本仓有自己的固件版本，跟上游底座版本（`24.10.7`）分开记：

- 版本号写在根目录 `VERSION`，形如 `1.0.1`；**每次改动都把小版本位 +1**（`1.0.1` → `1.0.2`），和当次改动一起提交，不单开提交
- CI 构建时自动读 `VERSION`，写进镜像的 `/etc/fwver`（`FW_VER=`）、`firmware.json`（`fw_version`）和 Release 说明
- 路由上「系统 → 备份/升级 → 在线升级」显示的是这个版本：`当前固件：v1.0.2（run-41…）`
- 是否"有新固件"仍按 `BUILD_ID`（`run-N`）判断，版本号只用于人看和对照

## 在 CI 上出包

> 2026-12-18：仓库里的 Actions 工作流 `imagebuilder.yml` 已删除，本仓不再在 GitHub 上自动出包，
> 下面的 CI 说明仅作历史参考；出包请走「在本地出包」或其它流水线。


Actions → **ImageBuilder 出包** → Run workflow，四个参数：

- `distro`：`immortalwrt`（默认）/ `openwrt`
- `version`：`24.10.7`
- `target`：`x86/64`
- `profile`：`x86/64` 用 `generic`；换目标先在日志里看「列出可用 PROFILE」那一步的输出
- `rootfs_partsize`：留空用官方默认；包多到放不下再填 `1024` 这类值
- `extra_name`：给镜像文件名加后缀，比如 `-n100`

产物只出两种，直接发到固定 Release `firmware-24.10.7-x86-64-full`（每次构建覆盖同名资产）：

- `immortalwrt-24.10.7-full-x86-64-generic-squashfs-combined.img.gz` —— 整盘固件（MBR + grub，BIOS 引导）
- `custom-installer-x86_64.iso` —— `build_iso` job 调 `18110512616/iso-installer-action@v1` 封装的可启动安装器，Live 里执行 `ddd` 全自动写盘

`build` job 只保留非 efi 的整盘镜像，ext4 变体、efi 变体、ImageBuilder 自带的两份 ISO、manifest、sha256sums 全部丢弃（主路由是 MBR + grub，efi 变体是 GPT 布局，SeaBIOS 下起不来）。发布前会清掉 Release 上除这两个以外的历史资产。

构建与 ISO 封装放在**同一个 job** 里串行跑完，不经过 artifact：账号级 artifact 存储配额已被别的仓吃满，传 artifact 会直接报 `Artifact storage quota has been hit`。

## 在本地出包

```sh
./scripts/build-local.sh                                  # 默认 immor 24.10.7 x86/64
DISTRO=openwrt TGT=x86/64 PROFILE=generic ROOTFS=1024 ./scripts/build-local.sh
```

产物落在 `dist/targets/x86-64/`。IB 会整包下载一次（约 100+ MB），缓存在 `~/.cache/ib`，第二次直接复用。

## 加包 / 改配置

**依赖来源（只认本仓）**：`thirdparty.txt` 里所有直链都指向**本仓 release**，构建过程不访问任何外部站点 ——
`deps-lucky-xiaojv-3.8.1`（lucky 二进制 + `luci-app-lucky` 3.0.0-31 + 中文包）、
`deps-daed-router-0.6.97`（daed-router 与面板，原在 NaiLink 仓，已转存）、
`deps-immortalwrt-24.10.7`（argon 主题等；smartdns 本体/面板/中文包原也登记在这里，2026-12-17 随 smartdns 下线一起从 `thirdparty.txt` 摘除，release 里的资产没删）。
Lucky 的 helper 脚本（`lucky-call`、`lucky-watchdog`、`luckyuci`）更直接放在 `pkg/lucky/data/` 与 `files/etc/config/lucky`，连 release 都不查。
本仓已是公开库，`github.com/.../releases/download/...` 可直接匿名下载；CI 与设备端的 `dl_asset()` 遇到需要鉴权（私有库/令牌失效）时会自动回落 API `releases/assets/<id>` + `Accept: application/octet-stream` 取文件。新增条目只要保证 URL 里的文件名与该资产名逐字一致即可。
注意 GitHub 上传资产时会把名字里的 `~` 规范成 `.`，带 `~` 版本号的包（如两个中文语言包）要按资产实际名写。

**离线构建（feed 与 ImageBuilder 也在本仓）**：构建阶段不再访问 `downloads.immortalwrt.org`。

| 资产 | release | 内容 |
|---|---|---|
| `feed-x86_64-24.10.7.tar` | `deps-feed-x86_64-24.10.7` | 解包出 `core/`（target 专用包，全量 101）、`kmods/`（全量 1142）、`base/luci/packages/routing/telephony`（按最近一次成功构建的 manifest 闭包，索引仍完整） |
| `immortalwrt-imagebuilder-24.10.7-x86-64.Linux-x86_64.tar.zst` | `deps-imagebuilder-24.10.7` | ImageBuilder 本体，sha256 写死在 workflow 里 |

两个坑（本地实测踩过，已写进 workflow 注释）：

- 源地址必须写 `file:<绝对路径>`（**单个斜杠**）。写成 `file:///abs` 会被 opkg 解析成 `///abs`，`opkg update` 拷索引时报 `copy_file: ///abs/... No such file or directory`，之后依赖解析全崩（表现是 `cannot find dependency cgi-io for luci-base`）。
- 每个 feed 目录必须同时有 `Packages` 与 `Packages.gz`，**opkg 更新 file: 源时只认 `.gz`**。

换版本时（比如 24.10.8）要重做三件事：重抓该版本的 feed 打包上传、把新的 ImageBuilder 传上去并改 workflow 里的 `IB_SHA256`、更新 `thirdparty.txt` 里各包版本。裁 feed 的方法：先跑一次联网构建拿到 `*.manifest`，按 manifest 里的包名去各 feed 的 `Packages` 索引匹配，只下这些 ipk；`targets/*/packages` 与 `kmods` 因为量小（约 84 MB）直接全量搬，省得漏 kmod。

**加包**：官方源里的写进 `packages.txt`；第三方包先在 `thirdparty.txt` 登记，再在 `packages.txt` 里照常写包名。注意几件事：

- `-dnsmasq dnsmasq-full` 这种成对写法要一起进，先剔后装；
- 第三方 ipk 会被下载进 ImageBuilder 的本地包目录 `packages/`，同时**关掉该仓库的签名校验**（`option check_signature`）：本地仓库没有 usign 签名，不关的话 opkg 会整段拒绝、报 `Unknown package`；
- 有的第三方 ipk 是「gzip 压缩的 tar」而不是标准 ar，直接塞进去有风险，`ipk-normalize.py` 会统一转成 ar；
- 只发裸二进制、不发 ipk 的项目（例如 XiaoJV 版 Lucky），用 `pkg/<包名>/` 写 `control` 和 `data/`，在 `thirdparty.txt` 里把处理方式标成 `lucky-core` 一类的标记，CI 现场打成 ipk；
- 包名拿不准就先不加，出一次包，从 `*.manifest` 里查实际名字。

**换 Lucky 版本**：当前锁定 **XiaoJV 3.8.1**（`lucky_3.8.1_Linux_x86_64_xiaojv.tar.gz`，配 `luci-app-lucky` 3.0.0-31）。上游 gdy666 的 2.x 版本线不再使用；要升级就同时改 `thirdparty.txt` 三条直链、`pkg/lucky/control` 的 `Version`，以及 `luci-app-lucky`/语言包版本，别只改其中一处。

**换 LuCI 的 SSL 变体要小心**：ImageBuilder 默认包已含 `libustream-openssl`，如果写 `luci-ssl`，它拉的是 `libustream-mbedtls` + `px5g-mbedtls`，和默认包抢同一个 `libustream-ssl.so`，必然 `check_data_file_clashes` 失败。用 `luci-ssl-openssl`。

**改首启行为**：放 `files/etc/uci-defaults/*.sh`，**按文件名排序执行**，首次开机各跑一次后自动删除。当前顺序：`05-netports.sh`（网口角色/PPPoE/LAN 地址）→ `30-lucky.sh` → `40-daed.sh` → `50-wg.sh`（原 `20-smartdns.sh` 随 smartdns 下线在 2026-12-17 删除）。新脚本要按数字前缀插进这条链，注意它跑在 `boot`(START=10) 里、早于 `network`(START=20)，所以别在里面起依赖网络的进程。

**放静态配置**：`files/etc/config/xxx` 会被作为镜像默认配置铺进去；用户升级用 sysupgrade 时保不保留取决于 `keep.d`，IB 出来的镜像没有 `keep.d`，升级会保留用户现有配置。

## WireGuard 客户端（域名入口）

外网入口固定用域名 **`cn.3779393.xyz`**，客户端 `Endpoint` 一律 `cn.3779393.xyz:51820`，不写公网 IP。原因：PPPoE 重拨后出口 IPv4 会变（`114.103.97.17` → `223.242.172.35` 都发生过），而域名由 lucky 的 DDNS 同时维护 **A（v4）+ AAAA（v6）**，重拨后几分钟内自动跟上，客户端配置不用重发。

参数集中在一个文件 `files/etc/config/wgclient`（域名、端口、DNS、AllowedIPs、MTU、keepalive），生成配置用镜像自带脚本：

```sh
wg-client-conf phone      # 对应 network.wgpeer_phone
wg-client-conf laptop     # 对应 network.wgpeer_laptop
```

输出是可以直接粘进 WireGuard 客户端的完整配置：服务端公钥由 `network.wg0.private_key` 现算，客户端私钥与 `Address` 从 `network.wgpeer_<名字>` 取，端口留空则跟随 `network.wg0.listen_port`。

**别用 LuCI 的「生成配置 / 二维码」按钮发配置**：`wireguard.js` 填的是 WAN 口当前公网 IP，重拨一次就失效，现象是客户端一直「等待握手」。要改域名只改 `wgclient.main.endpoint` 一处。

## 固件在线升级（fwupgrade）

入口已并入系统自带的「备份/升级」页面（视图 `system/flash-online` 包装内置 `view/system/flash`，
在「更新固件」下方追加「在线升级」区块），菜单里不再单独占一项，也不需要再点两层。

固件里内置 `/usr/sbin/fwupgrade`，从固定 Release `firmware-<版本>-x86-64` 拉镜像升级。

```sh
fwupgrade check            # 只看有没有新版
fwupgrade apply            # 下载 + 校验 + 刷写（保留配置）
fwupgrade apply --no-keep  # 不保留配置，/etc/config 回到镜像默认值
fwupgrade apply --detach   # 后台跑，SSH/网页断开也不中断
fwupgrade status           # 看进度状态
```

流程与保护：

1. 读 `firmware.json`（构建号 / 大小 / sha256），与 `/etc/fwver` 比对
2. 下载镜像 → `sha256sum` 比对 → `sysupgrade -T` 试算，任何一步不过直接中止
3. `sysupgrade -b` 备份当前配置到 `/root/pre-upgrade-<时间>.tar.gz`
4. `sysupgrade` 刷写并重启，`/etc/config` 与 `/etc/sysupgrade.conf` 里列的文件自动保留

注意点：

- **本仓是公开库**，`/etc/fwupgrade.conf` 里 `FW_TOKEN` 留空即可直连下载；只有改成私有库时才需要填只读 PAT（留空不影响公开库，填了过期令牌也会自动回落直连）
- **overlay 会被清空**：手工装进 overlay 的包升级后消失，只有打进镜像（`packages.txt` / `thirdparty.txt` / `files/`）的东西才会回来
- **x86 整盘写入没有 A/B**：刷坏了只能靠 PVE 快照回滚或 `custom-installer-x86_64.iso` 重装，升级前先打快照
- 构建时会把 `BUILD_ID / GIT_SHA / BUILD_TIME` 写进 `/etc/fwver`，用于版本比较
- `--no-keep` 走 `sysupgrade -n`，配置全清，首启 `uci-defaults` 会重新按网口数量决定 LAN/WAN 角色（单网口落 `.80` 旁路由形态、多网口落 `.10` 主路由形态并配 PPPoE）

## 已知边界

- **凭据随覆盖层直写**：本仓已转私有，`files/` 里直接带 root 密码哈希（`etc/shadow`）、WireGuard 私钥、PPPoE 账号密码、daed 面板凭据（原 `wing.db`，现已不再入库）。这些都不写进 README。
- **rootfs 分区**：x86 官方默认够装常规 LuCI 套件；要塞一堆第三方包就要 `rootfs_partsize` 调大。
- **ISO 自启镜像**：IB 只出 `img.gz`。要做开机即装的 ISO，得另加一步封装（之前那套独立 action 可以复用）。
- **内核模块类包**：能装，但必须是官方源里同版本发的（内核 magic 对得上）；自己编的 kmod 装不上。

## 构建期注意：feed 缺 ipk 会自动补

本地 feed 快照（`deps-feed-x86_64-24.10.7` 资产）里 **索引是全量的、ipk 只放历史装过的闭包**。后果是：往 `packages.txt` 里加一个以前没用过的包，索引能解析、文件却不存在，ImageBuilder 直接 `copy_file: … No such file or directory` 失败（2026-12-17 加 `sqlite3-cli` 就连挂两次）。

现在 `imagebuilder.yml` 在「解包本地 feed」之后有一步 **补齐 feed 缺失的 ipk**：按 `packages.txt` 展开依赖闭包（含 `Provides` 虚拟包名），只对「索引里有、本地缺文件」的包从上游补下——顺序是 `targets/<tgt>/packages/<fn>` → `packages/<ARCH>/packages/<fn>` → `packages-<ver>/<ARCH>/packages/<fn>`。本地已有的文件不会被重复下载，离线确定性不变；直接请求的包两边都取不到才会让构建失败，避免悄悄产出残包。

## 预置的开箱状态

`files/` 覆盖层把这些直接铺进镜像，刷完即用，不需要开机向导。

**2026-12-17 起：覆盖层 = 主路由现网快照**。配置类文件（`dhcp`、`firewall`、`system`、`daed`、`lucky`、`network`）与 daed 库、geodata 都是从那台 `192.168.1.10` 上现读下来落库的，目标是「刷完开机就是这个样子」，不用再点面板配一遍。网口角色（LAN/WAN 是哪个 eth）仍由 `05-netports.sh` 按实际网口数决定，其余全部静态。

| 项 | 行为 |
|---|---|
| LAN | 多网口：固定 `192.168.1.10`；**单网口：固定 `192.168.1.80`**、网关指向上级 `192.168.1.10`（旁路由/测试机形态） |
| WAN | 多网口：最后一个 `ethN` 作 WAN 走 PPPoE（`ipv6=auto`、keepalive 10）；单网口：不配 WAN、不拨号 |
| IPv6 | `wan.ipv6` 必须是 **`auto`**（或不写）。`ppp.sh` 只在 `ipv6` 为空/`auto` 时才置 `autoipv6=1` 并把 `AUTOIPV6=1` 传给 pppd，`ppp6-up` 才会动态建 `wan_6`（`proto=dhcpv6`、挂 `@wan`）去拿全局地址和前缀。写成显式 `ipv6 '1'` 会跳过这段，只剩 IPv6CP 的 `fe80`，`odhcpd` 一直报 `No default route present`、LAN 侧 IPv6 失效。LAN 侧 `ip6assign=64`。DHCPv6 按现网固化为 **`disabled`** + `ra=server` + `ra_slaac=1`（客户端走 SLAAC 拿 v6），`05-netports.sh` 不再覆盖这个值 |
| 主机名 / 时区 | `Router` / `CST-8` / `Asia/Shanghai`，`ttylogin=0` |
| 根目录属主 | **2026-12-18 新增** `02-rootfs-owner.sh`：首启把 `/` 与 `/overlay/upper` 的属主纠正为 `0:0`。现场那台 `192.168.1.10` 的 overlay 合并根目录是 `1234:1234`（构建机 uid 顺延进 upperdir），导致凡是「启动核心前先校验路径链属主」的组件直接失败——典型症状就是 Lucky 页面 `加载错误：Unsafe core parent directory: /`（`lucky_core.lua` 里 `must(root_managed(fs.lstat("/")))` 不过），版本号/构建日期读不出、「管理后台」按钮常灰，但服务本身在正常跑。chown 会 copy-up 写进 upperdir，重启后保留，脚本可重复执行 |
| root 密码 | 预置在 `files/etc/shadow`（sha512 哈希，非明文），权限 600 |
| 主题 | **MaoFan（猫点饭）1.3.0**（2026-12-17 从 Argon 换过来），装三件：`luci-theme-maofan`（主题）+ `luci-app-maofan`（`/admin/dashboard` 仪表盘首页）+ `maofan-data`（采集器/STUN 后端，起 `maofan-collector`）。**只装主题不装 app 首页会 404**（菜单项指向 `/admin/dashboard`，报 `No page is registered`，2026-12-17 在 .80 上踩到）。`maofan-data` 依赖的 `ucode`/`ucode-mod-fs/ubus/uci`/`rpcd` 在 24.10 默认都有。主题包的 `30-luci-theme-maofan` **只注册不激活**，默认主题由 `files/etc/uci-defaults/35-maofan-theme.sh` 显式设 `luci.main.mediaurlbase=/luci-static/maofan`（静态目录不存在时不动手，避免白屏） |
| DNS | **smartdns 已彻底移除（2026-12-17）**：本体二进制、`files/etc/config/smartdns`、`files/etc/smartdns/`（custom.conf 与 domain-set）、`20-smartdns.sh`、crontab 的 `updatefiles`，以及面板 `luci-app-smartdns` + 中文包全部删掉，6053 不再存在。现状：dnsmasq 配置随覆盖层固化（`files/etc/config/dhcp`，与现网逐项一致：单上游 `223.5.5.5` 明文、`noresolv=1`、`min_cache_ttl 3600`、`use_stale_cache 3600`、`cachesize 8000`、`nonegcache 1`、`dns_redirect 1`、`ednspacket_max 1232`、LAN 下发 `dhcp_option 6,223.5.5.5,1.1.1.1`）。`dns-hijack` 由 `10-dns-hijack.sh` 首启启用（原在 `20-smartdns.sh` 里，随 smartdns 下线迁出），用 nft 把客户端外部 53 劫回 dnsmasq:53。dnsmasq 的 `server` **必须用 `add_list` 写**：写成标量时生成配置里整行 `server=` 消失，所有查询直接 `REFUSED`（2026-12-17 现场踩过） |
| DNS 上游（daed 库） | smartdns 下线后 DNS 配置挪回 daed 自己的 `dns`（库 v8）：`upstream { alidns: 'tls://223.5.5.5:853'; cfdns: 'tls://apt.3779393.xyz:853' }`、`qname(geosite:cn) -> alidns`、`fallback: cfdns`（**上游行必须带引号写成 `名字: 'dial://…'`**，漏引号报 `no viable alternative at input ':'`，整份配置 `configuration_apply_failed`）。**不再加 dns.google 等三方上游**（2026-12-17 定：谷歌的不要）。要点：daed 0.6.97 **本身不开 DNS 监听端口**（停掉 dnsmasq 后查 `192.168.1.10:53`/`8.8.8.8:53` 都是 `connection refused`），这份 dns 只在嗅探/解析路径上生效，客户端实际解析仍由 dnsmasq → `223.5.5.5` 明文完成；境外域名能拿到干净地址（google `142.251.x`）靠的是 daed 这条 853。**853 是 OxiDNS（`oxidns`）的 DoT**，证书 Let's Encrypt `CN=apt.3779393.xyz`，不带 ALPN 或带 `dot` 都能握手，只拒 h2/http1.1 —— **不能用 curl 测这个端口**（curl 会带 h2/http1.1，被回 `peer doesn't support any known protocol`，看着像「不是 DoT」）。阿里 853 实测可用：`time_connect 0.017s`，证书 `*.alidns.com`、SAN 含 `IP:223.5.5.5` |
| daed | 首启 `enabled=1`，**预置库**（2026-12-17 定：刷完即用，不再空库起步）：`files/etc/daed/wing.db` 是主路由现网库快照，`40-daed.sh` 补 `chmod 600`，等 rc.d/S99 自然启动 |
| daed 库 | 只预置 **一份**：`wing.db`（`configs.global.lan_interface="br-lan,wg0"`，多网口主路由形态）。库内含 `users`（面板 jwt_secret）、`configs` v9、`dns` v8、`routings` v30、节点 `apt-3779393`（`apt.3779393.xyz:443`）、分组 `proxy`，`systems` 里 `running=1` 且三个 running_*_version 与库对齐，所以首启直接应用，不用再「重新读取状态」。**单网口形态没有 wg0**，`05-netports.sh` 会在首启把这份库删掉（否则 dae 挂 BPF 找不到设备起不来），由 daed 自建空库，需在面板里把 `lan_interface` 设成 `br-lan` 再配节点 |
| daed 分流巡检 | **已下线（2026-12-17 定）**：`/usr/bin/daed-route-check.sh` 与 `files/etc/crontabs/root` 里的 `10 * * * *` 项都已删除，crontab 已清空（连 smartdns 的 `updatefiles` 也随 smartdns 下线一起删，`files/etc/crontabs/root` 整份移除）。原脚本做两件事：`curl --resolve apt.3779393.xyz:853:<节点IP>` 用 `time_connect` 判节点可达（853 是 DoT，TLS 会因 ALPN 被拒，别看退出码），以及 routing 里缺 `dip(138.2.114.220) -> direct` 就补回去并重启 daed。**代价**：节点直连那条规则现在靠人手维护——面板里重新套用分流预设会覆盖掉 routing，节点 IP 丢了就会回到「代理拨自己」的回环（症状是所有新建连接超时、`pppoe-wan` 上抓不到 SYN） |
| daed 分流规则 | **2026-12-17 定案：gfw 预设（库 v30）** —— `pname(NetworkManager, systemd-resolved, dnsmasq) -> must_direct`、`dip(geoip:private) -> direct`、`domain(geosite:gfw) -> proxy`，随后 Telegram 九段 `dip(149.154.160.0/20、91.108.4/8/12/16/56.0/22、91.105.192.0/23、95.161.64.0/20、185.76.151.0/24) -> proxy`，`fallback: direct`。实测（`.60` 客户端）：google/youtube/x/github 全 200、baidu 200、出口 `138.2.114.220`；TG 五个 DC（`149.154.175.50`、`149.154.167.50`、`149.154.175.100`、`149.154.167.91`、`91.108.56.130`）TCP 443 全部 `outbound=proxy` 建连成功。**三条踩过的结论**：① gfw 域名表本来就含 google 系，能不能开 google 取决于客户端是否拿到干净解析 + SNI 能否被 sniff 出来，`domain(geosite:google)` 补一条无效；② **必须从 LAN 客户端测**，在路由器本机 `curl` 走的是 `fallback: direct`（本机 socket 不经 eBPF），恒 000，别当成分流坏了；③ MTProto 是 IP 直连、无 SNI，域名规则救不了手机 TG，九段 IP 必须留。**注意**：面板里重新套用一次分流预设会把 routing 整份写回纯 gfw，九段会丢 |
| daed 节点自身直连 | 节点 IP `138.2.114.220`（vless `apt.3779393.xyz:443` 解析到的就是它）在 gfw 版里靠 `fallback: direct` 天然直连，**不需要**显式 `dip(138.2.114.220) -> direct`。只有把 fallback 改成 `proxy` 时才必须补这条：否则路由器与局域网访问节点 IP 的连接会被再送进代理、代理从节点拨自己 → 回环，表现是新建连接全超时（`pppoe-wan` 上连 SYN 都抓不到，只有代理自身已有连接的残包） |
| daed 地理数据 | `files/etc/daed/geodata/` 预置 `activation.json` + `current → data-1988199096` + `geoip.dat`(16.6MB)/`geosite.dat`(11.8MB)/两个 `.sha256sum`/`version.json`（版本 `202612162203`，取自现场，共约 28MB）。**必须预置**：否则首启 daed 要联网下载 geodata，内网还没通、节点也还没起时会卡在「没数据 → 起不来 → 没网」的死循环里。镜像体积因此大了约 28MB（`rootfs_partsize` 1024 够用）。**权限必须是 `700`/`600`（递归）**：同一份字节完全相同的数据，主路由上 600/700 正常，镜像铺下来变 644/755 时 daed 直接 `dae.Run: unsafe geodata receipt` fatal 起不来（2026-12-17 刷 .80 实测），`40-daed.sh` 里用 `find` 递归收紧。`/usr/share/v2ray`（`/usr/share/daed` 软链过去）那套数据**没有 `gfw` 分类**，所以这份 daed 自家 geodata 不能省——省了 `geosite:gfw` 规则解析直接报 `code gfw not found`，分流回滚成 direct |
| daed 内核模块 | daed 的 eBPF 依赖 `sch_ingress`、`sch_clsact`、`act_bpf`、`cls_bpf`、`veth`。**这些模块默认不加载**，缺失时 dae 会停在 `Loading eBPF programs and maps into the kernel...` 然后直接打印 `Ready`（静默失败），现象是进程在跑、面板正常、节点自测健康，但任何流量都不进代理。`40-daed.sh` 首启先 `modprobe` 这几个模块，自检里再校验 `Loaded eBPF programs and maps` 是否出现，缺失就补 modprobe 后重启 daed |
| crontab | `files/etc/crontabs/root` 是**空文件**（现网也一样，smartdns 的 `updatefiles` 与 daed 巡检都已下线）。留着这份空文件是因为 `crond` 需要它存在；以后加定时任务直接往里写，`/etc/init.d/cron restart` 即可 |
| 防火墙 | `files/etc/config/firewall` 按现网固化：`lan` zone 的 `network` 含 `wg0`、`wg_in` 放行 WAN 侧 UDP 51820、`fullcone=1`/`flow_offloading=1`、`include LUCKY_go → /var/etc/LUCKY.include`。`50-wg.sh` 里同名改动是幂等兜底，两者不冲突 |
| P2P 上行封堵 | **2026-12-17 新增**：`files/etc/init.d/p2pblock` + `files/etc/config/p2pblock`，首启由 `45-p2pblock.sh` enable 并立刻建表。起因：`192.168.1.161`（vivo Y33e）跑抖音系 App 的 P2P 边缘分发，稳定上行 2.3Mbps 打向 80+ 个国内家宽节点（UDP 8214，报文 1184 字节满包；同一时刻 SNI 只有 `amemv.com`/`douyinpic.com`/`ecombdapi.com`/`qishui.com`）。**必须用 raw 优先级**：fw4 的 forward 链里 `ct state established,related accept` 排在用户规则之前，用 `/etc/config/firewall` 加 rule 只能拦新连接，老会话照传（实测规则命中 400+ 包，上行仍是 2.35Mbps）；`raw(-300)` 钩在 conntrack 之前，出向 `sport=8214` 与入向 `dport=8214` 双向硬断。生效后该机上行 2.35 → 0.02 Mbps，抖音播放不受影响（回落 CDN）。改 `enabled`/`host` 列表后 `/etc/init.d/p2pblock restart` 即可 |
| 软件流量卸载 | **默认关闭**：`files/etc/config/firewall` 里 `flow_offloading '0'` + `flow_offloading_hw '0'`。开关在 LuCI「网络 → 防火墙 → 常规设置 → 软件流量卸载 / 硬件流量卸载」，或 `uci set firewall.@defaults[0].flow_offloading='1' && uci commit firewall && fw4 restart`。开启后吞吐正常（客户端侧实测 872~962 Mbps，CPU 29~34%），但**流量会绕过接口计数器**——LuCI 实时速率、`nlbwmon`、`/proc/net/dev` 的 `pppoe-wan` 数字全部严重偏低（同为 900Mbps 时计数器只有 0.1Mbps），排查网络问题别拿路由侧速率当依据，要在客户端测 |
| Lucky | 3.8.1，`-cd /etc/config/lucky.daji -ds` 读现成配置。配置目录 `files/etc/config/lucky.daji` 是 **2026-12-17 现场整份快照**（`base`/`cron`/`ddns`/`portforward`/`reverseproxy`/`ssl`/`securitygroups`/`stun`/`logscenter`/`ipfilter` 等 13 个 `.lkcf` + `ipfilter`、`portforward`、`stun` 三个子目录），**3897→22 反代、DDNS、端口转发、SSL 证书配置刷完就在**，不用重配；运行时状态（`porttrapdb` 的 leveldb 文件、`.runtime/*.json`、`*.lock`）不入库，首启由 lucky 自建。`30-lucky.sh` 负责 enable + 自检 |
| Lucky 面板 | XiaoJV 的 `luci-app-lucky 3.0.0-31`（js 版）。它的 js 靠 `/usr/libexec/lucky-call`、`/usr/libexec/lucky-watchdog` 拿状态，这两个 helper 和 UCI 模板 `/etc/config/lucky`（= gdy666/luci-app-lucky 仓库里 `lucky/files/luckyuci`）都不在 luci ipk 里，而是 `lucky` 主程序包的文件，已随 `pkg/lucky/data/` 一起铺。缺了就会报「加载错误 … 未找到资源」。3.8.1 的 `-help` 没有 `-adminCheck`，`lucky-call` 会自动退回 legacy 分支（靠 `-setconf`/`-baseConfInfo`）。另外 `/etc/config/lucky` 还是菜单注册的硬前提（controller 里 `access()` 判断），必须铺 |
| 中文包 | `luci-i18n-base`、`firewall`、`lucky`、`package-manager` 全在（`smartdns` 的中文包随 smartdns 一起移除），缺 package-manager 的 lmo 菜单里「软件包」会显示 "Software" |
| WireGuard | 多网口：`wg0 192.168.9.1/24`、UDP 51820、MTU 1280，两个对端的私钥/公钥已预置（现有客户端配置刷机后继续可用）；客户端出口统一走域名 `cn.3779393.xyz:51820`，用 `wg-client-conf` 生成（见「WireGuard 客户端（域名入口）」一节）；**单网口：整段停用**（删 wg0 与对端，避免抢 `192.168.9.0/24` 回程路由） |

判板口径是物理网口数（`ls /sys/class/net | grep -E '^eth[0-9]+$'`）：`≥2` 走主路由分支，`=1` 走旁路由分支，`0` 保留 `files/etc/config/network` 的兜底（LAN `192.168.1.10`）。

> 公开库不需要 token：镜像内置 `/etc/fwupgrade.conf`（600），`FW_TOKEN` 留空，直接走
> `releases/download` 匿名下载。若以后改回私有库，在「备份/升级 → 在线升级」里粘贴只读 PAT 覆盖即可；
> 该文件在 `/etc/sysupgrade.conf` 保留清单里，刷机不会丢。脚本 `fwupgrade json` 会输出 `token: true/false`。

> 镜像不再内置任何令牌（历史版本曾内置一个 PAT，仓库转公开后已移除）：公开库匿名直连即可，
> 出厂即能检查/下载固件，页面不会再要求填令牌。
