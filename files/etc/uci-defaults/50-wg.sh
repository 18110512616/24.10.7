#!/bin/sh
# 50-wg.sh —— WireGuard 回家隧道 wg0（服务端 192.168.9.1/24，UDP 51820）
#
# 搬自 fanchmwrt 的 files/etc/uci-defaults/99-custom.sh 同名段，逻辑不变：
#   * 接口由 netifd 的 wireguard proto 托管，对端段类型 wireguard_wg0；
#   * 密钥不在仓库里，首启现场 wg genkey 生成，每台设备各一把；
#   * 幂等重建：已有私钥一律沿用，不覆盖，避免把已分发出去的客户端配置弄失效；
#   * 对端段里额外存「对端自己的私钥」——netifd 握手不用它，只为让 LuCI
#     「生成配置 / 二维码」按钮可点（wireguard.js 以 private_key 是否存在决定 disabled）。
#
# 闸门：只有拨号主路由才启用。旁路由也跟着起一份的话，它会用 192.168.9.0/24
# 去抢回程路由，从主路由隧道进来的客户端访问它会 SYN 到、SYN-ACK 被塞进它自己的
# 隧道，客户端表现是「点了完全没反应」。

LOG="/etc/config/uci-defaults-log.txt"

# 物理网口数（与 05-netports.sh 同一套口径），用于默认路由为空时的兜底判定
_WG_ETH_COUNT=$(ls /sys/class/net 2>/dev/null | grep -E '^eth[0-9]+$' | grep -c .)
_WG_DEFAULT="$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')"
_WG_ON=0

# 单网口一律按旁路由 / 测试机处理，直接强制停用（与 05-netports.sh 的单网口分支
# 是同一口径：那里已经把 192.168.1.80 定为 LAN，这台机器不是拨号主路由）。
# 不靠默认路由判断，因为旁路由的默认路由可能指向上级 192.168.1.10 或干脆为空。
if [ "$_WG_ETH_COUNT" -eq 1 ]; then
	_WG_FORCE_OFF=1
	echo "wg0: single physical iface -> bypass/test router, home tunnel forced off." >> "$LOG"
else
	_WG_FORCE_OFF=0
fi

if [ "$_WG_FORCE_OFF" = "1" ]; then
	:
else
case "$_WG_DEFAULT" in
	pppoe*|ppp*|3g*|qmi*|wwan*)
		_WG_ON=1
		echo "wg0: default route on $_WG_DEFAULT, treat as main router, enable home tunnel." >> "$LOG"
		;;
	"")
		# uci-defaults 跑在开机很早，pppd 还没起来，ip route 常为空；
		# 多网口（WAN=末口、其余 LAN）视为拨号主路由。
		if [ "$_WG_ETH_COUNT" -ge 2 ]; then
			_WG_ON=1
			echo "wg0: no default route yet at boot, but $_WG_ETH_COUNT physical ifaces -> main router, enable home tunnel." >> "$LOG"
		else
			echo "wg0: no default route yet at boot, single physical iface -> bypass/test router, skip home tunnel." >> "$LOG"
		fi
		;;
	*)
		echo "wg0: default route on $_WG_DEFAULT (not a dial-up iface), treat as bypass/test router, skip home tunnel." >> "$LOG"
		;;
esac
fi

if [ "$_WG_ON" = "1" ]; then
	# 密钥现场生成。wg 由 wireguard-tools 提供；取不到时退回 32 字节随机数的 base64
	# （WireGuard 私钥就是这个形状，curve25519 使用时自行钳位）。
	_wg_keygen() {
		if command -v wg >/dev/null 2>&1; then
			wg genkey
		else
			head -c 32 /dev/urandom | base64
		fi
	}
	_wg_pubkey() {
		if command -v wg >/dev/null 2>&1; then
			printf '%s' "$1" | wg pubkey 2>/dev/null
		fi
	}

	_WG_SRV_KEY=$(uci -q get network.wg0.private_key)
	[ -n "$_WG_SRV_KEY" ] || _WG_SRV_KEY=$(_wg_keygen)
	_WG_LAPTOP_KEY=$(uci -q get network.wgpeer_laptop.private_key)
	[ -n "$_WG_LAPTOP_KEY" ] || _WG_LAPTOP_KEY=$(_wg_keygen)
	_WG_PHONE_KEY=$(uci -q get network.wgpeer_phone.private_key)
	[ -n "$_WG_PHONE_KEY" ] || _WG_PHONE_KEY=$(_wg_keygen)

	uci -q delete network.wg0
	uci set network.wg0=interface
	uci set network.wg0.proto='wireguard'
	uci set network.wg0.private_key="$_WG_SRV_KEY"
	uci set network.wg0.listen_port='51820'
	uci set network.wg0.mtu='1280'
	uci -q delete network.wg0.addresses
	uci add_list network.wg0.addresses='192.168.9.1/24'

	uci -q delete network.wgpeer_laptop
	uci set network.wgpeer_laptop=wireguard_wg0
	uci set network.wgpeer_laptop.description='laptop'
	uci set network.wgpeer_laptop.private_key="$_WG_LAPTOP_KEY"
	_WG_PUB_LAPTOP=$(_wg_pubkey "$_WG_LAPTOP_KEY")
	[ -n "$_WG_PUB_LAPTOP" ] && uci set network.wgpeer_laptop.public_key="$_WG_PUB_LAPTOP"
	uci -q delete network.wgpeer_laptop.allowed_ips
	uci add_list network.wgpeer_laptop.allowed_ips='192.168.9.2/32'

	uci -q delete network.wgpeer_phone
	uci set network.wgpeer_phone=wireguard_wg0
	uci set network.wgpeer_phone.description='phone'
	uci set network.wgpeer_phone.private_key="$_WG_PHONE_KEY"
	_WG_PUB_PHONE=$(_wg_pubkey "$_WG_PHONE_KEY")
	[ -n "$_WG_PUB_PHONE" ] && uci set network.wgpeer_phone.public_key="$_WG_PUB_PHONE"
	uci -q delete network.wgpeer_phone.allowed_ips
	uci add_list network.wgpeer_phone.allowed_ips='192.168.9.3/32'

	if [ -z "$_WG_PUB_LAPTOP" ] || [ -z "$_WG_PUB_PHONE" ]; then
		echo "WARN: wg tool missing, peer public keys not derived; add peers manually in LuCI." >> "$LOG"
	fi
	echo "wg0: keys ready (existing kept); re-export client configs in LuCI if keys were just generated." >> "$LOG"

	# wg0 并入 lan zone（幂等 add_list）。按 zone 名字找 lan，找不到才回退 @zone[0]。
	_WG_LAN_ZONE=$(uci show firewall 2>/dev/null | sed -n "s/^firewall\.\([^.]*\)\.name='lan'$/\1/p" | head -1)
	[ -n "$_WG_LAN_ZONE" ] || _WG_LAN_ZONE="@zone[0]"
	# 注意：外层用双引号时内层单引号会作为字面进 value（变成 "'wg0'"），
	# fw4 认不出接口名，wg0 静默留在 zone 外 → 隧道进来的流量被 forward policy drop。
	uci -q add_list "firewall.$_WG_LAN_ZONE.network=wg0"

	# WAN 侧入站放行 UDP 51820：wg0 挂 lan zone 只放行「隧道解封后的流量」，
	# 握手包是从 pppoe-wan 进来的、按入口归 wan zone（input REJECT），
	# 少了这条客户端永远握不上手，表现是「一直等待握手、无流量」。
	uci -q delete firewall.wg_in
	uci set firewall.wg_in=rule
	uci set firewall.wg_in.name='allow-wg-51820'
	uci set firewall.wg_in.src='wan'
	uci set firewall.wg_in.proto='udp'
	uci set firewall.wg_in.dest_port='51820'
	uci set firewall.wg_in.target='ACCEPT'
	uci set firewall.wg_in.family='any'
else
	# 旁路由 / 测试机：整段清掉，不留 192.168.9.1/24 的本地路由
	uci -q delete network.wg0
	for _peer in $(uci show network 2>/dev/null | sed -n "s/^network\.\(wgpeer_[a-z0-9_]*\)=wireguard_wg0$/\1/p"); do
		uci -q delete "network.$_peer"
	done
	uci -q del_list firewall.@zone[0].network='wg0'
	uci -q delete firewall.wg_in
fi

uci -q commit network
uci -q commit firewall
exit 0
