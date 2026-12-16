# 24.10.7 ImageBuilder 出包仓

基于 **ImageBuilder** 出 OpenWrt / ImmortalWrt 24.10.7 固件：不编译整棵源码树，只拼包 + 铺覆盖层，一次出包几分钟。

## 这个仓库里有什么

| 路径 | 作用 |
|---|---|
| `packages.txt` | 要装的包清单，一行一个；`-xxx` 表示从默认包里剔除 |
| `files/` | 覆盖层，原样铺进镜像根目录（首启脚本、配置、主题资源都放这里） |
| `.github/workflows/imagebuilder.yml` | CI：下载 ImageBuilder → 校验 sha256 → 构建 → 传 artifact / 打 tag 发 Release |
| `scripts/build-local.sh` | 同一个流程的本地版，先在本机验包清单 |

## 在 CI 上出包

Actions → **ImageBuilder 出包** → Run workflow，四个参数：

- `distro`：`immortalwrt`（默认）/ `openwrt`
- `version`：`24.10.7`
- `target`：`x86/64`
- `profile`：`x86/64` 用 `generic`；换目标先在日志里看「列出可用 PROFILE」那一步的输出
- `rootfs_partsize`：留空用官方默认；包多到放不下再填 `1024` 这类值
- `extra_name`：给镜像文件名加后缀，比如 `-n100`

产物在 workflow 的 artifact 里，包含 `*.img.gz`、`*.manifest`、`sha256sums`。打 `v*` tag 会额外发一个 Release。

## 在本地出包

```sh
./scripts/build-local.sh                                  # 默认 immor 24.10.7 x86/64
DISTRO=openwrt TGT=x86/64 PROFILE=generic ROOTFS=1024 ./scripts/build-local.sh
```

产物落在 `dist/targets/x86-64/`。IB 会整包下载一次（约 100+ MB），缓存在 `~/.cache/ib`，第二次直接复用。

## 加包 / 改配置

**加包**：写进 `packages.txt` 就行。注意几件事：

- `-dnsmasq dnsmasq-full` 这种成对写法要一起进，先剔后装；
- 如果包在第三方源里（自己的 ipk 仓），ImageBuilder 默认只认官方 `downloads.*.org` 的仓库，得先改 `repositories.conf` 或者把 ipk 塞进 `files/` 手动装；
- 包名拿不准就先不加，出一次包，从 `*.manifest` 里查实际名字。

**改首启行为**：放 `files/etc/uci-defaults/*.sh`，首次开机执行一次后自动删除。示例见 `files/etc/uci-defaults/00-defaults.sh`（时区、主机名、NTP）。

**放静态配置**：`files/etc/config/xxx` 会被作为镜像默认配置铺进去；用户升级用 sysupgrade 时保不保留取决于 `keep.d`，IB 出来的镜像没有 `keep.d`，升级会保留用户现有配置。

## 已知边界

- **不写死凭据**：这是公开仓库，`files/` 里别放密码、token、私钥。要首启播种账号密码，走仓库 Secret + workflow 渲染（需要时再加）。
- **rootfs 分区**：x86 官方默认够装常规 LuCI 套件；要塞一堆第三方包就要 `rootfs_partsize` 调大。
- **ISO 自启镜像**：IB 只出 `img.gz`。要做开机即装的 ISO，得另加一步封装（之前那套独立 action 可以复用）。
- **内核模块类包**：能装，但必须是官方源里同版本发的（内核 magic 对得上）；自己编的 kmod 装不上。
