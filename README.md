# 24.10.7 ImageBuilder 出包仓

基于 **ImageBuilder** 出 OpenWrt / ImmortalWrt 24.10.7 固件：不编译整棵源码树，只拼包 + 铺覆盖层，一次出包几分钟。

## 这个仓库里有什么

| 路径 | 作用 |
|---|---|
| `packages.txt` | 要装的包清单，一行一个；`-xxx` 表示从默认包里剔除 |
| `thirdparty.txt` | 第三方包登记表（包名 + 直链 + 可选处理方式），CI 下载后并进本地包仓库 |
| `pkg/<包名>/` | 现场打包用的元数据：`control` 与 `data/`，供只提供裸二进制/压缩包的第三方项目打成 ipk |
| `files/` | 覆盖层，原样铺进镜像根目录（首启脚本、配置、主题资源都放这里） |
| `.github/workflows/imagebuilder.yml` | CI：取本仓镜像的 ImageBuilder 与本地 feed → 校验 → 离线拼包 → 发固定 Release |
| `scripts/dl-asset.sh` | 私有库资产下载函数（web 路径恒 404，走 API + octet-stream），workflow 里 `source` 后用 |
| `scripts/build-local.sh` | 同一个流程的本地版，先在本机验包清单 |
| `scripts/ipk-normalize.py` | gzip-tar 形式的 ipk 转标准 ar；`--index` 生成 Packages 索引；`--pack` 把 `pkg/` 打成 ipk |

## 在 CI 上出包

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
`deps-immortalwrt-24.10.7`（smartdns 本体与面板、smartdns/package-manager 中文包、argon 主题，原在官方源，已转存）。
Lucky 的 helper 脚本（`lucky-call`、`lucky-watchdog`、`luckyuci`）更直接放在 `pkg/lucky/data/` 与 `files/etc/config/lucky`，连 release 都不查。
本仓是私有库，`github.com/.../releases/download/...` 的 web 路径恒 404，CI 的 `dl_asset()` 会自动解析 tag → 走 API `releases/assets/<id>` + `Accept: application/octet-stream` 取文件；新增条目只要保证 URL 里的文件名与该资产名逐字一致即可。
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

**改首启行为**：放 `files/etc/uci-defaults/*.sh`，**按文件名排序执行**，首次开机各跑一次后自动删除。当前顺序：`05-netports.sh`（网口角色/PPPoE/LAN 地址）→ `20-smartdns.sh` → `30-lucky.sh` → `40-daed.sh` → `50-wg.sh`。新脚本要按数字前缀插进这条链，注意它跑在 `boot`(START=10) 里、早于 `network`(START=20)，所以别在里面起依赖网络的进程。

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

## 已知边界

- **凭据随覆盖层直写**：本仓已转私有，`files/` 里直接带 root 密码哈希（`etc/shadow`）、WireGuard 私钥、PPPoE 账号密码、daed 面板凭据（`wing.db`）。这些都不写进 README。
- **rootfs 分区**：x86 官方默认够装常规 LuCI 套件；要塞一堆第三方包就要 `rootfs_partsize` 调大。
- **ISO 自启镜像**：IB 只出 `img.gz`。要做开机即装的 ISO，得另加一步封装（之前那套独立 action 可以复用）。
- **内核模块类包**：能装，但必须是官方源里同版本发的（内核 magic 对得上）；自己编的 kmod 装不上。

## 预置的开箱状态

`files/` 覆盖层把这些直接铺进镜像，刷完即用，不需要开机向导。

| 项 | 行为 |
|---|---|
| LAN | 多网口：固定 `192.168.1.10`；**单网口：固定 `192.168.1.80`**、网关指向上级 `192.168.1.10`（旁路由/测试机形态） |
| WAN | 多网口：最后一个 `ethN` 作 WAN 走 PPPoE（`ipv6=auto`、keepalive 10）；单网口：不配 WAN、不拨号 |
| IPv6 | `wan.ipv6` 必须是 **`auto`**（或不写）。`ppp.sh` 只在 `ipv6` 为空/`auto` 时才置 `autoipv6=1` 并把 `AUTOIPV6=1` 传给 pppd，`ppp6-up` 才会动态建 `wan_6`（`proto=dhcpv6`、挂 `@wan`）去拿全局地址和前缀。写成显式 `ipv6 '1'` 会跳过这段，只剩 IPv6CP 的 `fe80`，`odhcpd` 一直报 `No default route present`、LAN 侧 IPv6 失效。LAN 侧 `ip6assign=64`，`05-netports.sh` 同时把 `dhcp.lan.dhcpv6` 设成 `server` |
| 主机名 / 时区 | `Router` / `CST-8` / `Asia/Shanghai`，`ttylogin=0` |
| root 密码 | 预置在 `files/etc/shadow`（sha512 哈希，非明文），权限 600 |
| 主题 | `luci-theme-argon 2.4.3`，不装 `luci-app-argon-config` |
| DNS | smartdns 监听 **6053**（只绑 lo），dnsmasq 单上游 `127.0.0.1#6053`，`dns-hijack` 用 nft 劫持本机 53 到 dnsmasq。dnsmasq 的 `server` **必须用 `add_list` 写**：写成标量时生成配置里整行 `server=` 消失，所有查询直接 `REFUSED`（2026-12-17 现场踩过） |
| DNS 上游 | cn → 阿里 DoH `https://223.5.5.5/dns-query`（兼 default 组兜底）；out → 自建 DoT `tls://138.2.114.220:853`（主）+ Cloudflare DoH `https://1.1.1.1/dns-query`（兜底），**同组并行、取最快应答**。2026-12-17 现场：PPPoE 重拨换出口 IP 后，自建机把新 IP 当扫描源拉黑（新建 TCP 到 22/80/443/853 全 timeout、老 443 长连接靠 conntrack 还活着），out 组单点全挂，境外域名集体 SERVFAIL 且要等 2.6s 超时；加 CF 兜底后恢复（google `142.251.x`、github `20.200.245.247`）。**2026-12-17 复核：853 就是 OxiDNS（`oxidns`）的 DoT**，证书 Let's Encrypt（`CN=apt.3779393.xyz`），不带 ALPN 或带 `dot` 都能握手，只拒 h2/http1.1 —— 所以**不能用 curl 测这个端口**，curl 会带 h2/http1.1，会被 oxidns 回 `peer doesn't support any known protocol`，看起来像「不是 DoT」。修掉下面那条回环规则后实测这条 DoT 可用：临时摘掉 CF 只剩 DoT，`www.google.com`、`github.com` 均正常解析；三条上游在面板里的显示名固定为 `cn` / `proxy` / `CF`（UCI `option name`，只影响 LuCI 显示、不进 `smartdns.conf`）。out 组就这两条（自建 OxiDNS DoT 主 + CF DoH 兜底），**不再加 dns.google 等三方上游**（2026-12-17 定） |
| daed | 首启 `enabled=1`，预置 `wing.db`（dns 上游 `udp://127.0.0.1:6053`，跟随 smartdns 端口），等 rc.d/S99 自然启动 |
| daed 库两版 | `wing.db` = `lan_interface:"br-lan,wg0"`（多网口）；`wing.db-single` = `lan_interface:"br-lan"`（单网口，由 `05-netports.sh` 自动覆盖）。单网口没有 wg0，dae 挂 BPF 找不到设备会起不来，所以必须换 |
| daed 分流巡检 | `/usr/bin/daed-route-check.sh` + cron 每小时 :10 跑（`files/etc/crontabs/root`）。功能探测：`curl --resolve apt.3779393.xyz:853:<节点IP>`，`time_connect` 非 0 即视为节点可达（853 是 DoT，TLS 会因 ALPN 被拒，别用退出码判断）；规则纠正：`wing.db` 的 routing 里没有 `dip(138.2.114.220) -> direct` 就补回去（锚点 `dip(geoip:private) -> direct`，缺失则插在 `fallback: proxy` 之前），写完重启 daed 再复测。依赖 `sqlite3-cli`（已进 `packages.txt`）。退出码 0 正常 / 1 已纠正 / 2 需人工，日志 `/var/log/daed-route-check.log`（自截 200 行） |
| daed 分流规则 | 两版库的分流改成纯 IP 判定：`dip(192.168.1.0/24) -> direct`、`dip(geoip:cn) -> direct`、`dip(geoip:private) -> direct`、Telegram 九段 `dip(...) -> proxy`、`fallback: proxy`。**不再用 `domain(geosite:...)`**：这套 `v2ray-geosite` 数据上实测域名分类完全不命中，且路由里一旦出现 geosite 行，后面整段 IP 规则也不进内核（日志只报 `Routing match set len: 1/1024`、`Health check ... [direct]`），境外流量全落到 fallback。改成 geoip:cn 直连 + fallback proxy 后，百度走 direct、google/youtube 明确 `outbound=proxy`（实测 rc=0） |
| daed 节点自身直连 | 代理节点 IP 必须显式直连：`dip(138.2.114.220) -> direct`（vless 节点 `apt.3779393.xyz:443` 解析到的就是它）。缺这条时，路由器本机与局域网访问该 IP 的连接会命中 `fallback: proxy` 被再送进代理，代理再从节点自己拨自己 → 回环，表现是所有新建连接超时（`pppoe-wan` 上连 SYN 都抓不到，只有代理自身已有连接的残包）。2026-12-17 现场加规则后：443 由超时变 `HTTP/2 200`、853 的 TCP 42ms 可连；节点换 IP 时这条要跟着改 |
| daed 内核模块 | daed 的 eBPF 依赖 `sch_ingress`、`sch_clsact`、`act_bpf`、`cls_bpf`、`veth`。**这些模块默认不加载**，缺失时 dae 会停在 `Loading eBPF programs and maps into the kernel...` 然后直接打印 `Ready`（静默失败），现象是进程在跑、面板正常、节点自测健康，但任何流量都不进代理。`40-daed.sh` 首启先 `modprobe` 这几个模块，自检里再校验 `Loaded eBPF programs and maps` 是否出现，缺失就补 modprobe 后重启 daed |
| Lucky | 3.8.1，`-cd /etc/config/lucky.daji -ds` 读现成备份，`30-lucky.sh` 负责 enable + 自检 |
| Lucky 面板 | XiaoJV 的 `luci-app-lucky 3.0.0-31`（js 版）。它的 js 靠 `/usr/libexec/lucky-call`、`/usr/libexec/lucky-watchdog` 拿状态，这两个 helper 和 UCI 模板 `/etc/config/lucky`（= gdy666/luci-app-lucky 仓库里 `lucky/files/luckyuci`）都不在 luci ipk 里，而是 `lucky` 主程序包的文件，已随 `pkg/lucky/data/` 一起铺。缺了就会报「加载错误 … 未找到资源」。3.8.1 的 `-help` 没有 `-adminCheck`，`lucky-call` 会自动退回 legacy 分支（靠 `-setconf`/`-baseConfInfo`）。另外 `/etc/config/lucky` 还是菜单注册的硬前提（controller 里 `access()` 判断），必须铺 |
| 中文包 | `luci-i18n-base`、`firewall`、`lucky`、`smartdns`、`package-manager` 全在，缺 smartdns 的 lmo 会整片英文，缺 package-manager 的 lmo 菜单里「软件包」会显示 "Software" |
| WireGuard | 多网口：`wg0 192.168.9.1/24`、UDP 51820、MTU 1280，两个对端的私钥/公钥已预置（现有客户端配置刷机后继续可用）；客户端出口统一走域名 `cn.3779393.xyz:51820`，用 `wg-client-conf` 生成（见「WireGuard 客户端（域名入口）」一节）；**单网口：整段停用**（删 wg0 与对端，避免抢 `192.168.9.0/24` 回程路由） |

判板口径是物理网口数（`ls /sys/class/net | grep -E '^eth[0-9]+$'`）：`≥2` 走主路由分支，`=1` 走旁路由分支，`0` 保留 `files/etc/config/network` 的兜底（LAN `192.168.1.10`）。
