# 24.10.7 固件出包仓

用 **ImageBuilder** 拼包：不编译整棵源码树，只按清单装包 + 铺一层文件覆盖层，几分钟出一个可刷的整盘镜像。
底座 **ImmortalWrt 24.10.7 / x86-64**，MBR + grub（BIOS 引导），rootfs 1024 MB。

## 当前固件里有什么

| 组成 | 说明 |
|---|---|
| LuCI | 中文语言包（base / firewall / package-manager）+ firewall，HTTP 面板（未装 SSL 变体） |
| 主题 | **MaoFan（猫点饭）** 三件套：主题本体 + `luci-app-maofan` 仪表盘首页 + `maofan-data` 采集后端。直接跟随自建主题仓的「最新正式版」（`releases/latest/download/<包>_all.ipk`） |
| 代理 | **daed-router 0.6.97**（自用 fork 转存），预置分流库、geodata、内核模块加载与首启自检 |
| 反代 / 证书 / DDNS | **Mdns 0.1.19（自研）**：域名反向代理（默认 `:9999`）、ACME 证书自动申请续签、DDNS。二进制与 LuCI 入口页随镜像铺入，管理面板是二进制自带的 Web UI（`:8888`） |
| DNS | `dnsmasq-full`，单上游明文、`noresolv`；上游 53 由 nft 劫回本机；境外解析交给 daed 的 DoT 配置 |
| VPN | WireGuard 回家隧道（多网口启用，单网口停用），客户端配置走域名入口 |
| 运维 | `curl`、`tcpdump`、`openssh-sftp-server`、`sqlite3-cli`（手工排查 daed 库用） |
| 在线升级 | 自带 `fwupgrade`，从本仓固定 Release 拉镜像，LuCI「备份/升级」页内嵌入口 |

网络、防火墙、DHCP、分流等配置都是**静态预置**的，刷完开机即用，不需要走开机向导。当前仓库版本号见 `VERSION`。

## 仓库结构

| 路径 | 作用 |
|---|---|
| `VERSION` | 本仓固件版本号，每次改动 +1 小版本 |
| `packages.txt` | 走 opkg 安装的包清单，一行一个，`-xxx` 表示剔除默认包 |
| `thirdparty.txt` | 不在官方源里的包：包名 + 直链 + 处理方式，构建时解文件铺进覆盖层 |
| `pkg/<包名>/` | 只发裸二进制的项目（当前是 Mdns）在这里写 `control` 与 `data/`（init 脚本 + LuCI 入口页），构建时随 `mdns-core` 一起铺进覆盖层 |
| `files/` | 文件覆盖层，原样铺进镜像根目录：首启脚本、静态配置、面板视图 |
| `.github/workflows/imagebuilder.yml` | CI：拉镜像与本地 feed → 校验 → 拼包 → 封 ISO → 发固定 Release |
| `scripts/dl-asset.sh` | 资产下载函数，公开库直连、需要鉴权时回落 API |
| `scripts/ipk-normalize.py` | ipk 规范化（gzip-tar → 标准 ar）、生成 Packages 索引、把 `pkg/` 打成 ipk |
| `scripts/ipk-to-overlay.py` | 把 ipk 里的文件直接铺进覆盖层（绕开 opkg） |
| `scripts/build-local.sh` | 与 CI 同流程的本地版，用于先验包清单 |

## 版本号规则

本仓固件版本与上游底座版本（`24.10.7`）分开记：

- 版本写在根目录 `VERSION`，形如 `1.0.4`；**每次改动把小版本位 +1**，随当次改动一起提交，不单开提交
- 构建时读 `VERSION`，写进镜像 `/etc/fwver`（`FW_VER=`）、`firmware.json`（`fw_version`）和 Release 说明
- 在线升级页面显示「当前固件：v1.0.4（构建 run-N…）」
- 判断「有没有新固件」仍按 `/etc/fwver` 的 `BUILD_ID`（`run-N`）比对，版本号只用于人眼对照

## 出包

### 云端（GitHub Actions）

Actions → **ImageBuilder 出包** → Run workflow：

| 参数 | 默认 | 说明 |
|---|---|---|
| `distro` | `immortalwrt` | 也可选 `openwrt` |
| `version` | `24.10.7` | 上游底座版本 |
| `target` | `x86/64` | |
| `profile` | `generic` | 换目标先看「列出可用 PROFILE」那步的输出 |
| `rootfs_partsize` | `1024` | 装 daed/mdns 后 300 不够 |
| `extra_name` | 空 | 给镜像文件名加后缀，如 `-n100` |

产物与发布：

- Release tag 固定 `firmware-24.10.7-x86-64`，每次构建覆盖同名资产，只保留三个：
  `firmware-x86-64.img.gz`（整盘镜像）、`firmware.json`（构建号 / 大小 / sha256）、`custom-installer-x86_64.iso`（可启动安装器，Live 里全自动写盘）
- 发布前按白名单清理历史资产，其余（旧的多格式 img.gz、ImageBuilder 原名镜像、manifest、sha256sums）全部删除
- 只保留非 efi 的整盘镜像：主路由是 MBR + grub，efi 变体是 GPT 布局，SeaBIOS 起不来
- 构建与 ISO 封装在**同一个 job** 串行完成，不走 artifact（账号级 artifact 配额已被占满，传会直接失败）

### 本地

```sh
./scripts/build-local.sh
DISTRO=openwrt TGT=x86/64 PROFILE=generic ROOTFS=1024 ./scripts/build-local.sh
```

产物在 `dist/targets/x86-64/`；ImageBuilder 整包缓存在 `~/.cache/ib`，第二次直接复用。本地版不生成 `/etc/fwver`、`firmware.json`，也不发 Release。

## 依赖来源

`thirdparty.txt` 里的直链**全部指向本仓 Release**，构建不依赖外部站点：

- Mdns 二进制：v1.0.8 起改用自研 mdns，直接取 mdns 仓 `releases/download/v0.1.19/mdns-linux-amd64`（裸 ELF，sha256 `899b111a…` 与 mdns 仓 `SHA256SUMS.txt` 一致），不再转存到本仓
- `deps-daed-router-0.6.97`：daed-router 与面板
- `deps-immortalwrt-24.10.7`：剩余中文语言包等
- 主题三件套：指向自建主题仓 `releases/latest/download`，主题发新版后下次构建自动跟上

ImageBuilder 本体与 feed 也在本仓（`deps-imagebuilder-24.10.7`、`deps-feed-x86_64-24.10.7`），构建阶段不访问 `downloads.immortalwrt.org`。本地 feed 的索引是全量的、ipk 只放历史用过的闭包，所以 workflow 里有一步「补齐 feed 缺失的 ipk」：按 `packages.txt` 展开依赖闭包，只对「索引里有、本地缺文件」的包从上游补下，本地已有文件不重复下载。

几个容易踩的点：

- opkg 在 runner 上装到几十个包会稳定 Segmentation fault，所以能铺文件的包一律走覆盖层（`thirdparty.txt`），`packages.txt` 只留真正需要包管理器语义的
- 本地源地址必须写 `file:<绝对路径>`（单斜杠）；写成 `file:///abs` 会被解析成 `///abs`，`opkg update` 拷索引直接失败
- 每个 feed 目录必须同时有 `Packages` 与 `Packages.gz`，opkg 更新本地源只认 `.gz`
- 第三方包目录要关掉签名校验（`option check_signature`），否则 opkg 报 `Unknown package`
- GitHub 上传资产会把名字里的 `~` 规范成 `.`，带 `~` 版本号的包按资产实际名写

## 覆盖层与首启行为

`files/etc/uci-defaults/*.sh` 按文件名排序执行，首次开机各跑一次后自动删除，执行期在 `boot`（早于 `network`），所以不要在脚本里起依赖网络的常驻进程。

| 脚本 | 作用 |
|---|---|
| `02-rootfs-owner.sh` | 把 `/` 与 `/overlay/upper` 属主纠正为 `0:0`。构建机 uid 顺延进 upperdir 会让根目录变成非 root 属主，凡是「启动前校验路径链属主」的组件会直接失败（典型症状是组件报 `Unsafe core parent directory: /`，版本号读不出、面板按钮常灰） |
| `05-netports.sh` | 按物理网口数决定 LAN/WAN 角色，详见下节 |
| `10-dns-hijack.sh` | 启用 `dns-hijack` 服务，用 nft 把客户端发往外部 53 的查询劫回本机 dnsmasq |
| `30-mdns.sh` | 补 `S95mdns` 开机链接、启用 Mdns，15 秒后自检进程是否在跑，结果写进 `/etc/config/uci-defaults-log.txt` |
| `35-maofan-theme.sh` | 把默认主题切到 MaoFan（主题包自身的 uci-defaults 只注册不激活；静态目录不存在时不动手，避免白屏） |
| `40-daed.sh` | 补库文件权限（600）、`modprobe` eBPF 依赖模块、启用 daed，并在启动后校验 eBPF 程序是否真的加载 |
| `45-p2pblock.sh` | 启用 P2P 上行封堵并立即建表 |
| `50-wg.sh` | 多网口时启用 wg0 与对端；单网口时删掉 wg0（避免抢回程路由） |

判板口径是物理网口数（`ls /sys/class/net | grep -E '^eth[0-9]+$'`）：

- **≥2 个**：最后一个 `ethN` 作 WAN 走 PPPoE（`ipv6=auto`），其余并进 `br-lan`，LAN 固定 `192.168.1.10`，wg 隧道启用
- **=1 个**：唯一网口归 LAN，固定 `192.168.1.80`、网关指向 `192.168.1.10`（旁路由/测试机形态），不配 WAN、不拨号，删掉预置 daed 库（无 wg0 时 dae 挂不上 BPF）
- **0 个**：不动配置，用 `files/etc/config/network` 的兜底

## 预置的开箱状态

配置类文件（`network`、`dhcp`、`firewall`、`system`、`daed`、`mdns`、`wgclient`）都是按现网快照固化的，网口角色由 `05-netports.sh` 按实际网口数决定，其余静态生效。

| 项 | 行为 |
|---|---|
| LAN / WAN | 见上节判板规则 |
| IPv6 | WAN 的 `ipv6` 必须是 `auto`（或留空），显式 `1` 会跳过 pppd 的动态 `wan_6` 建立；LAN `ip6assign=64`；DHCPv6 关闭、`ra=server` + `ra_slaac=1`，客户端走 SLAAC |
| 主机名 / 时区 | `Router` / `CST-8` / `Asia/Shanghai`，串口登录关闭 |
| DNS | dnsmasq 单上游明文、`noresolv=1`、`min_cache_ttl`/`use_stale_cache` 3600、`cachesize 8000`、`nonegcache 1`、`dns_redirect 1`、LAN 下发 DNS 双地址。`server` 必须用 `add_list` 写，写成标量会导致生成的配置整行丢失、所有查询被 `REFUSED` |
| DNS（daed 侧） | 库内 `dns` 配置两个 DoT 上游 + `qname(geosite:cn)` 分流 + fallback。上游行必须写成 `名字: 'dial://…'`（带引号），否则整份配置应用失败。daed 本身不监听 53，客户端解析仍由 dnsmasq 完成 |
| daed | 首启 `enabled=1`，预置库（`wing.db`）：节点、`proxy` 分组、`lan_interface=br-lan,wg0`、`systems.running=1`，开局即应用，不用再点「重新读取状态」 |
| daed 分流 | gfw 预设 + Telegram 九段 IP 直连代理，`fallback: direct`。分流巡检定时代码已下线，节点自身直连依靠 fallback；一旦把 fallback 改成 `proxy`，必须显式补节点 IP 到 direct，否则代理会拨自己形成回环 |
| daed 地理数据 | `files/etc/daed/geodata/` 预置 geoip/geosite（约 28 MB）：不预置则首启要联网下载，内网未通时会卡在「没数据→起不来→没网」。权限必须递归收成 700/600，否则 daed 直接 `unsafe geodata receipt` 起不来；`/usr/share/v2ray` 那套没有 `gfw` 分类，替代不了 |
| daed 内核模块 | `sch_ingress`、`sch_clsact`、`act_bpf`、`cls_bpf`、`veth` 默认不加载，缺了 dae 会静默失败（进程在跑、面板正常、流量不代理），`40-daed.sh` 首启 modprobe 并自检 |
| 防火墙 | `fullcone=1`，`wg0` 并入 lan zone，放行 WAN 侧 51820。原 Lucky 的 `LUCKY_go` include 已删（那脚本由 Lucky 运行时生成，换 Mdns 后文件不存在会让 fw4 每次 reload 报错）；Mdns 的反代端口由它自己写 `mdnsauto_*` 规则并 `fw4 reload`，面板 `:8888` 只在内网访问 |
| 软件流量卸载 | **默认开启软件卸载**（`flow_offloading=1`、`flow_offloading_hw=0`），FullCone NAT 与 FullCone NAT6 同时开启（`fullcone=1`、`fullcone6=1`）。开了卸载流量会绕过 conntrack 记账：客户端列表、`nlbwmon` 这类按连接统计的口径会明显偏低；主题仪表盘顶部的实时速率读的是物理网口字节计数，不受影响 |
| P2P 上行封堵 | `p2pblock` 服务 + `p2pblock` 配置，用 raw 优先级在 conntrack 之前双向断掉指定端口的 P2P 上行。挂在 fw4 的 forward 链拦不住已建立会话，必须 raw。改 `enabled`/`host` 后 restart 该服务即可 |
| Mdns | 0.1.19 常驻（procd 托管，崩溃 5 秒内重启，1 小时 5 次上限）。UCI 只有 `enabled` / `port` / `conf` 三项，真正的配置由二进制写到 `/etc/mdns/mdns.json`（目录首启自建、权限 700）。默认 `GOGC=50` + `GOMEMLIMIT=48MiB` 控内存 |
| Mdns 面板 | 二进制内嵌 Vue 前端，直接开 `http://<路由IP>:8888/`；LuCI 里「服务 → Mdns」是入口页（`menu.d` + `acl.d` + `overview.js`，随 `pkg/mdns/data` 铺入），不装 `luci-app-mdns` ipk 也能用 |
| crontab | `files/etc/crontabs/root` 是空文件（crond 需要它存在），现有定时任务全部下线 |
| 在线升级配置 | `/etc/fwupgrade.conf` 留在 `/etc/sysupgrade.conf` 保留清单里，刷机不丢 |

## WireGuard 客户端（域名入口）

外网入口固定用域名，客户端 `Endpoint` 一律写域名 + `51820`，不写公网 IP：PPPoE 重拨后出口 IPv4 会变，域名由 DDNS 同时维护 A/AAAA，重拨后几分钟内自动跟上，客户端配置不用重发。

参数集中在 `files/etc/config/wgclient`（域名、端口、DNS、AllowedIPs、MTU、keepalive），用镜像自带脚本生成客户端配置：

```sh
wg-client-conf phone       # 对应 network.wgpeer_phone
wg-client-conf laptop      # 对应 network.wgpeer_laptop
```

输出可直接粘进 WireGuard 客户端：服务端公钥由 `network.wg0.private_key` 现算，客户端私钥与地址取 `network.wgpeer_<名字>`，端口留空则跟随 `wg0.listen_port`。

不要用 LuCI 自带的「生成配置 / 二维码」按钮发配置：它填的是 WAN 当前公网 IP，重拨一次就失效（客户端一直「等待握手」）。要换域名只改 `wgclient.main.endpoint` 一处。

## 固件在线升级（fwupgrade）

入口在系统自带「备份/升级」页面内（视图 `system/flash-online` 包一层，追加「在线升级」区块），菜单里不单独占一项。

```sh
fwupgrade check            # 只看有没有新版
fwupgrade apply            # 下载 + 校验 + 刷写（保留配置）
fwupgrade apply --no-keep  # 不保留配置，/etc/config 回到镜像默认值
fwupgrade apply --detach   # 后台执行，SSH/网页断开不中断
fwupgrade status           # 看进度与版本
```

流程与保护：

1. 读 Release 里的 `firmware.json`（构建号 / 大小 / sha256），与 `/etc/fwver` 比对
2. 下载镜像 → `sha256sum` 比对 → `sysupgrade -T` 试算，任何一步不过直接中止
3. `sysupgrade -b` 备份当前配置到 `/root/pre-upgrade-<时间>.tar.gz`
4. `sysupgrade` 刷写并重启，`/etc/config` 与 `/etc/sysupgrade.conf` 列出的文件自动保留

注意：

- 本仓是公开库，`/etc/fwupgrade.conf` 里 `FW_TOKEN` 留空即可直连下载；只有改回私有库时才需要填只读令牌，填了失效令牌也会自动回落直连
- **overlay 会被清空**：手工装进 overlay 的包升级后消失，只有打进镜像（`packages.txt` / `thirdparty.txt` / `files/`）的东西才会回来
- **x86 整盘写入没有 A/B**：刷坏了只能靠 PVE 快照回滚或用安装器 ISO 重装，升级前先打快照
- `--no-keep` 走 `sysupgrade -n`，配置全清，首启 `uci-defaults` 会按网口数重新决定 LAN/WAN 角色

## 维护注意

- **覆盖层里带敏感文件**：`files/` 下有系统账号数据库、拨号账号、WireGuard 密钥、第三方服务凭据等，仓库已转为公开，改动这些文件时注意不要在文档、提交信息里复述内容；需要外传时走私下渠道
- **换底座版本**（如 24.10.8）要做三件事：重抓该版本 feed 打包上传、换 ImageBuilder 并改 workflow 里的 sha256、更新 `thirdparty.txt` 里各包版本
- **rootfs 分区**：x86 默认 300 MB 装不下 daed/mdns，默认给到 1024
- **内核模块类包**：只能用官方源同版本发布的，自编 kmod 装不上
- **LuCI SSL 变体**：默认已含 `libustream-openssl`，要 HTTPS 用 `luci-ssl-openssl`；写 `luci-ssl` 会拉 mbedtls 版抢同一个 `libustream-ssl.so`，必然文件冲突
- **换 Mdns 版本**：改 `thirdparty.txt` 那条直链的 tag/文件名 + `pkg/mdns/control` 的 `Version`（两处必须一致）；LuCI 入口页是固定文件，一般不用动。当前锁定 0.1.19
- **加包**：官方源里的写 `packages.txt`；第三方的先登记 `thirdparty.txt`，再在 `packages.txt` 写包名。包名拿不准就先出一次包，从 `*.manifest` 里查实际名字

## 更新记录

### v1.0.8（2026-12-29）

- **Lucky 整套换成自研 Mdns 0.1.19**：删掉 `thirdparty.txt` 里 Lucky 二进制 + 面板 + 中文包三条、`files/etc/config/lucky`、`files/etc/config/lucky.daji/`（整套 .lkcf）、`files/etc/uci-defaults/30-lucky.sh`、`pkg/lucky/`
- 新增 `mdns-core` 处理方式（workflow + `thirdparty.txt`）：裸 ELF 直接 `install` 成 `/usr/bin/mdns`，init 与 LuCI 入口页取自 `pkg/mdns/data`，建 `S95mdns` 开机链接
- 新增 `files/etc/config/mdns`（`enabled=1`、`port=8888`）与 `files/etc/uci-defaults/30-mdns.sh`（补齐开机链接 + 拉起 + 15 秒自检写日志）
- `files/etc/config/firewall` 删掉 `LUCKY_go` include（Lucky 运行时才生成的 `/var/etc/LUCKY.include`，留着每次 reload 报错）
- 注意：Lucky 的 `.lkcf` 是加密格式，旧的反代 / DDNS / 证书规则**无法迁移**，要在 Mdns 面板里重建

### v1.0.7

- 去掉 `/etc/maofan/model`，型号改由主题端写死

### v1.0.6

- 面板机型名固定为 Intel 4415U（`/etc/maofan/model`）
