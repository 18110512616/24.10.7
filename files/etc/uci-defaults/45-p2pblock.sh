#!/usr/bin/env sh
# 45-p2pblock.sh —— 首启启用「P2P 上行封堵」
#
# 只做两件事：确保 rc.d 链接存在，然后立刻把 nft 表建起来（不用等下次重启）。
# 被拦的终端在 /etc/config/p2pblock 里配置（默认 192.168.1.161 的 UDP 8214）。
# 规则细节与「为什么用 raw 优先级」见 /etc/init.d/p2pblock 注释。

LOGFILE="/etc/config/uci-defaults-log.txt"
INIT="/etc/init.d/p2pblock"

if [ ! -x "$INIT" ]; then
	echo "p2pblock: $INIT 不存在，跳过" >> "$LOGFILE"
	exit 0
fi

if [ ! -f /etc/config/p2pblock ]; then
	echo "p2pblock: 缺 /etc/config/p2pblock，跳过" >> "$LOGFILE"
	exit 0
fi

"$INIT" enable >/dev/null 2>&1
"$INIT" restart >/dev/null 2>&1 || "$INIT" start >/dev/null 2>&1

if nft list table inet p2pblock >/dev/null 2>&1; then
	echo "p2pblock: 已生效（$(nft list table inet p2pblock | grep -c 'drop comment') 条规则）" >> "$LOGFILE"
else
	echo "p2pblock: 表未建立，检查 /etc/config/p2pblock" >> "$LOGFILE"
fi
exit 0
