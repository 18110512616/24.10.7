#!/bin/sh
# 05-netports.sh —— 首启按实际网口数量决定 LAN/WAN 角色
#
# 规则：
#   网口 >= 2：最后一个 ethN 作 WAN 并配 PPPoE 拨号，其余全部并进 br-lan（LAN），
#              LAN 固定 192.168.1.10（拨号主路由形态），wg 回家隧道照常启用
#   只有 1 个：唯一网口归 LAN，固定 192.168.1.80、网关指向上级 192.168.1.10
#              （旁路由 / 测试机形态），不配 WAN、不拨号，并停用 wg 回家隧道
#              （旁路由起 wg0 会用 192.168.9.0/24 抢回程路由），daed 库切单网口版
#   一个都没探测到：什么都不动，用 files/etc/config/network 里的兜底
#
# 在 boot 阶段跑，network 服务（START=20）随后启动，当轮即生效，不需要重启网络。

LOG="/etc/config/uci-defaults-log.txt"
PPPOE_USER="18110512616"
PPPOE_PASS="377939"

# 两种形态的 LAN 地址。单网口落在旁路由位置，必须避开主路由 192.168.1.10，
# 否则刷完直接和主路由撞 IP，整段网络的管理页都打不开。
LAN_IP_MAIN="192.168.1.10"
LAN_IP_BYPASS="192.168.1.80"
LAN_GW_BYPASS="192.168.1.10"

ETH=$(ls /sys/class/net 2>/dev/null | grep -E '^eth[0-9]+$' | sed 's/^eth//' | sort -n)
CNT=$(printf '%s\n' "$ETH" | grep -c .)

if [ "$CNT" -lt 1 ]; then
	echo "netports: no eth* interface found, keep /etc/config/network as is" >> "$LOG"
	exit 0
fi

# 清掉兜底里的 ports，按实际重排
uci -q delete network.brlan.ports

if [ "$CNT" -ge 2 ]; then
	WAN_NUM=$(printf '%s\n' "$ETH" | tail -n 1)
	WAN_DEV="eth$WAN_NUM"

	for n in $(printf '%s\n' "$ETH" | sed '$d'); do
		uci -q add_list network.brlan.ports="eth$n"
	done

	uci -q set network.lan.device='br-lan'
	uci -q set network.lan.proto='static'
	uci -q set network.lan.ipaddr="$LAN_IP_MAIN"
	uci -q set network.lan.netmask='255.255.255.0'
	uci -q set network.lan.ip6assign='64'
	uci -q delete network.lan.gateway

	uci -q set network.wan.device="$WAN_DEV"
	uci -q set network.wan.proto='pppoe'
	uci -q set network.wan.username="$PPPOE_USER"
	uci -q set network.wan.password="$PPPOE_PASS"
	uci -q set network.wan.ipv6='auto'
	uci -q set network.wan.keepalive='10'

	# ipv6 必须是 auto：ppp.sh 只在 ipv6 为空/auto 时才置 autoipv6=1，
	# 才会把 AUTOIPV6=1 传给 pppd，ppp6-up 才会动态建 wan_6（proto=dhcpv6、挂 @wan）。
	# 写成显式 '1' 会跳过这段，只出 fe80，拿不到全局 IPv6 和前缀。
	uci -q delete network.wan6

	echo "netports: ${CNT} ports, LAN=eth$(printf '%s\n' "$ETH" | sed '$d' | tr '\n' ' ' | sed 's/ $//;s/ /,eth/g'), WAN=${WAN_DEV} (PPPoE)" >> "$LOG"

	# 主路由形态：覆盖层只铺一份多网口版 daed 库（/etc/daed/wing.db）；
	# 早年的单网口版 wing.db-single 已不再入库，这里只做历史残留清理。
	rm -f /etc/daed/wing.db-single
else
	ONLY="eth$(printf '%s\n' "$ETH" | head -n 1)"
	uci -q add_list network.brlan.ports="$ONLY"
	uci -q delete network.wan
	uci -q delete network.wan6

	# 单网口 = 旁路由 / 测试机：固定 192.168.1.80，网关指向上级，不拨号
	uci -q set network.lan.device='br-lan'
	uci -q set network.lan.proto='static'
	uci -q set network.lan.ipaddr="$LAN_IP_BYPASS"
	uci -q set network.lan.netmask='255.255.255.0'
	uci -q set network.lan.gateway="$LAN_GW_BYPASS"
	uci -q set network.lan.ip6assign='64'

	# 停用 wg 回家隧道：删接口和两把对端，避免 netifd 拉起 wg0 抢 192.168.9.0/24
	uci -q delete network.wg0
	for _peer in $(uci show network 2>/dev/null | sed -n "s/^network\.\(wgpeer_[a-z0-9_]*\)=wireguard_wg0$/\1/p"); do
		uci -q delete "network.$_peer"
	done

	# daed 预置库是按多网口主路由形态做的（configs.global 里 lan_interface="br-lan,wg0"）。
	# 单网口形态没有 wg0，dae 挂 BPF 时找不到设备会直接起不来，所以这里把预置库删掉，
	# 首启由 daed 自建空库，在面板里把 lan_interface 设成 br-lan 后再配节点/分流。
	rm -f /etc/daed/wing.db
	# 预置 geodata 是配合预置库的（gfw 分类只在 daed 自家 geodata 里，/usr/share/v2ray 没有）。
	# 库删了就没有引用它的分流规则，留着反而多一份 28MB 状态，挪开让 daed 用系统自带数据。
	if [ -d /etc/daed/geodata ] && [ ! -d /etc/daed/geodata.off ]; then
		mv /etc/daed/geodata /etc/daed/geodata.off
	fi
	echo "netports: 单网口形态已删除预置 daed 库（lan_interface 含 wg0），首启自建库；geodata 挪为 geodata.off" >> "$LOG"

	echo "netports: single port ${ONLY}, LAN=${LAN_IP_BYPASS} gw=${LAN_GW_BYPASS}, WAN off, wg0 disabled" >> "$LOG"
fi

uci -q commit network

# DHCP/DNS 已静态固化（files/etc/config/dhcp，与主路由现网一致：dhcpv6=disabled + ra=server
# + ra_slaac，客户端走 SLAAC 拿 IPv6）。这里不再覆盖 dhcpv6，否则每次刷机都把现网值改掉。

# 覆盖层里的 /etc/shadow 是 600，首启后会被系统放宽成 644，这里收回。
[ -f /etc/shadow ] && chmod 600 /etc/shadow
exit 0
