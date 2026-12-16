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
	uci -q set network.lan.ip6assign='60'
	uci -q delete network.lan.gateway

	uci -q set network.wan.device="$WAN_DEV"
	uci -q set network.wan.proto='pppoe'
	uci -q set network.wan.username="$PPPOE_USER"
	uci -q set network.wan.password="$PPPOE_PASS"
	uci -q set network.wan.ipv6='1'
	uci -q set network.wan.keepalive='10'

	echo "netports: ${CNT} ports, LAN=eth$(printf '%s\n' "$ETH" | sed '$d' | tr '\n' ' ' | sed 's/ $//;s/ /,eth/g'), WAN=${WAN_DEV} (PPPoE)" >> "$LOG"

	# 主路由形态：单网口版 daed 库用不上，删掉免得占位
	rm -f /etc/daed/wing.db-single
else
	ONLY="eth$(printf '%s\n' "$ETH" | head -n 1)"
	uci -q add_list network.brlan.ports="$ONLY"
	uci -q delete network.wan

	# 单网口 = 旁路由 / 测试机：固定 192.168.1.80，网关指向上级，不拨号
	uci -q set network.lan.device='br-lan'
	uci -q set network.lan.proto='static'
	uci -q set network.lan.ipaddr="$LAN_IP_BYPASS"
	uci -q set network.lan.netmask='255.255.255.0'
	uci -q set network.lan.gateway="$LAN_GW_BYPASS"
	uci -q set network.lan.ip6assign='60'

	# 停用 wg 回家隧道：删接口和两把对端，避免 netifd 拉起 wg0 抢 192.168.9.0/24
	uci -q delete network.wg0
	for _peer in $(uci show network 2>/dev/null | sed -n "s/^network\.\(wgpeer_[a-z0-9_]*\)=wireguard_wg0$/\1/p"); do
		uci -q delete "network.$_peer"
	done

	# daed 库里 lan_interface 写的是 "br-lan,wg0"（多网口主路由形态），
	# 单网口没有 wg0，dae 挂 BPF 时找不到设备会起不来，这里换成单网口版库。
	if [ -f /etc/daed/wing.db-single ]; then
		cp -f /etc/daed/wing.db-single /etc/daed/wing.db
		chmod 600 /etc/daed/wing.db
		echo "netports: daed 库切换为单网口版（lan_interface=br-lan）" >> "$LOG"
	fi

	echo "netports: single port ${ONLY}, LAN=${LAN_IP_BYPASS} gw=${LAN_GW_BYPASS}, WAN off, wg0 disabled" >> "$LOG"
fi

uci -q commit network

# 覆盖层里的 /etc/shadow 是 600，首启后会被系统放宽成 644，这里收回。
[ -f /etc/shadow ] && chmod 600 /etc/shadow
exit 0
