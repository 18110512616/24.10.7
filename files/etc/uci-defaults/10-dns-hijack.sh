#!/usr/bin/env sh
# 10-dns-hijack.sh —— 首启启用「明文 DNS 劫持」
#
# 作用：把客户端手写的外部 53 查询（v4/v6、udp/tcp）重定向回本机 dnsmasq:53，
# 让「手动把 DNS 改成 8.8.8.8」这类设置也走我们的解析链路；私网段与本机地址显式放行，
# 内网里别的 DNS 服务（旁路由、自建解析器）不会被误劫。规则细节见 /etc/init.d/dns-hijack。
#
# 为什么单独一个脚本：这段代码原来在 20-smartdns.sh 里，2026-12-17 smartdns 下线时
# 那个脚本整份删掉，劫持表就没人启用了（客户端手改 DNS 会绕过解析）。挪到这里与 DNS 方案解耦。
#
# 幂等：enable 遇已有链接是空操作；restart 在 nft 表已存在时会先删后建。

LOGFILE="/etc/config/uci-defaults-log.txt"
INIT="/etc/init.d/dns-hijack"

if [ ! -x "$INIT" ]; then
	echo "dns-hijack: $INIT 不存在，跳过" >> "$LOGFILE"
	exit 0
fi

# nft 是硬依赖：缺了 nft，脚本内部自己会 return 0，这里先记一笔便于排查
if [ ! -x /usr/sbin/nft ]; then
	echo "dns-hijack: 缺 /usr/sbin/nft（nftables-json），劫持不会生效" >> "$LOGFILE"
fi

"$INIT" enable >/dev/null 2>&1
"$INIT" restart >/dev/null 2>&1 || "$INIT" start >/dev/null 2>&1

echo "dns-hijack: 外部明文 53 -> 本机 dnsmasq:53（enabled + started）" >> "$LOGFILE"
exit 0
