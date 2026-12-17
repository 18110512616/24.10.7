#!/bin/sh
# 20-smartdns.sh —— 首启把客户端 DNS 收口到 SmartDNS（单实例 6053）
#
# 链路：客户端 → dnsmasq:53 → 127.0.0.1#6053(smartdns) → 国内 https://223.5.5.5/dns-query
#                                                         → 境外 tls://138.2.114.220:853（自建 DoT，主）
#                                                         → 境外 https://1.1.1.1/dns-query（CF DoH，兜底）
# 分流：/etc/smartdns/domain-set/cn.list 命中走 cn 组；proxy.list 命中走 out 组（custom.conf 定义）。
#
# 这里只做「让这条链路能跑起来」的最小动作，不搬运原蓝本里跟网口角色、PPPoE、WireGuard
# 有关的那套现场逻辑——那套强依赖具体机器，ImageBuilder 出的镜像可能刷到任意一台机器上。

LOGFILE="/etc/config/uci-defaults-log.txt"

# ---- 1. dnsmasq 侧：唯一上游指向 smartdns，不读运营商 WAN DNS ----
# server 必须以 list 形式写入，否则不会生成 `server=127.0.0.1#6053` 这一行。
if [ -f /etc/config/dhcp ]; then
	uci -q delete dhcp.@dnsmasq[0].server
	uci add_list dhcp.@dnsmasq[0].server='127.0.0.1#6053'
	uci -q set dhcp.@dnsmasq[0].noresolv='1'
	uci -q set dhcp.@dnsmasq[0].resolvfile='/etc/smartdns/resolv-file.disabled'
	# 阿里/腾讯的 NTP 域名会解析到私网地址，开启 rebind 保护时会被拒，这里放行。
	uci -q delete dhcp.@dnsmasq[0].rebind_domain
	uci add_list dhcp.@dnsmasq[0].rebind_domain='cn.ntp.org.cn'
	uci add_list dhcp.@dnsmasq[0].rebind_domain='ntp.aliyun.com'
	uci commit dhcp
	echo "dnsmasq: upstream -> 127.0.0.1#6053, noresolv=1" >> "$LOGFILE"
fi

# ---- 2. smartdns 侧：确保启用、端口与自动改 dnsmasq 都关掉 ----
# 自动改 dnsmasq（auto_set_dnsmasq）必须关：它会自己往 dnsmasq 塞上游，和上面那条打架。
if [ -f /etc/config/smartdns ] && [ -x /etc/init.d/smartdns ]; then
	uci -q set smartdns.@smartdns[0].enabled='1'
	uci -q set smartdns.@smartdns[0].port='6053'
	uci -q set smartdns.@smartdns[0].auto_set_dnsmasq='0'
	uci -q set smartdns.@smartdns[0].seconddns_enabled='0'
	# 旧的 853 监听（luci-app-smartdns 的 old_port 迁移项）必须关掉，否则实例会同时绑 853 和 6053，
	# 排查时容易又对不上端口。
	uci -q set smartdns.@smartdns[0].old_enabled='0'
	uci commit smartdns
	/etc/init.d/smartdns enable 2>/dev/null
	/etc/init.d/smartdns restart 2>/dev/null || /etc/init.d/smartdns start 2>/dev/null
	echo "smartdns: port=6053 enabled" >> "$LOGFILE"

	# anti-AD 清单不入包（2MB），先落空占位保证 custom.conf 里的 domain-set 有实体，
	# 再后台拉一次；之后交给每天 05:00 的 updatefiles。
	mkdir -p /etc/smartdns/domain-set
	[ -s /etc/smartdns/domain-set/antiad.txt ] || : > /etc/smartdns/domain-set/antiad.txt
	( sleep 60; /etc/init.d/smartdns updatefiles ) >/dev/null 2>&1 &
fi

# ---- 3. 客户端一律用路由的 DNS：下发 + 劫持 ----
# 下发这一侧不需要额外配置：LAN 的 DHCP 不写 dhcp_option 6，dnsmasq 就把自己的地址作为
# DNS 发给客户端；客户端「手动改 DNS」这一侧靠 dns-hijack 兜住——把发往外部解析器的
# 明文 53（v4/v6、udp/tcp）重定向回本机 dnsmasq:53，再由它转给 6053 的 smartdns。
# 私网段与本机地址被显式放行，所以内网里别的 DNS 服务（旁路由、自建解析器）不会被误劫。
if [ -x /etc/init.d/dns-hijack ]; then
	/etc/init.d/dns-hijack enable 2>/dev/null
	/etc/init.d/dns-hijack restart 2>/dev/null || /etc/init.d/dns-hijack start 2>/dev/null
	echo "dns-hijack: external plaintext 53 -> local dnsmasq:53" >> "$LOGFILE"
fi

# ---- 4. 重启 dnsmasq 让上游生效 ----
/etc/init.d/dnsmasq restart 2>/dev/null || /etc/init.d/dnsmasq start 2>/dev/null

# ---- 5. 后台自检：给 smartdns 一点时间起来，看 6053 有没有人在听 ----
(
	sleep 20
	if netstat -ln 2>/dev/null | grep -q ':6053' || ss -ln 2>/dev/null | grep -q ':6053'; then
		echo "DNS self-check OK: smartdns listening on 6053" >> "$LOGFILE"
	else
		echo "DNS self-check PENDING: 6053 未监听，检查 /etc/init.d/smartdns status" >> "$LOGFILE"
	fi
) >/dev/null 2>&1 &

exit 0
