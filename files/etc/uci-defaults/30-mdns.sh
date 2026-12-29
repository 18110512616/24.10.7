#!/bin/sh
# 30-mdns.sh —— 首启就把 Mdns 拉起来（对齐原 30-lucky.sh 的职责）
#
# Mdns 本体是 overlay 直接铺进 /usr/bin/mdns 的裸 ELF（没有 opkg 安装过程，
# 所以不会自动建 rc.d 链接、也不会跑 postinst）。这里做三件事：
#   1) 兜底建配置目录（init 自己也会 mkdir，这里防首启目录竞态）
#   2) 补 rc.d 开机链接（init 的 START=95 → S95mdns）
#   3) 拉起服务，并后台自检一次，把结果写进首启日志
#
# 幂等：链接已存在时跳过 enable；restart 对已在跑的实例只是重载。

LOGFILE="/etc/config/uci-defaults-log.txt"

if [ ! -x /etc/init.d/mdns ] || [ ! -x /usr/bin/mdns ]; then
	echo "mdns: /etc/init.d/mdns 或 /usr/bin/mdns 不存在，跳过" >> "$LOGFILE"
	exit 0
fi

mkdir -p /etc/mdns

if [ -e /etc/rc.d/S95mdns ]; then
	echo "mdns: 已有开机链接，跳过 enable" >> "$LOGFILE"
else
	/etc/init.d/mdns enable 2>/dev/null && echo "mdns: enable 补建开机链接" >> "$LOGFILE"
fi
/etc/init.d/mdns restart 2>/dev/null || /etc/init.d/mdns start 2>/dev/null

PORT=$(uci -q get mdns.main.port || echo 8888)
echo "mdns: enabled + started, 面板 http://<路由IP>:$PORT/ , 反代默认 9999" >> "$LOGFILE"

(
	sleep 15
	if pgrep -f '/usr/bin/mdns' >/dev/null 2>&1; then
		echo "mdns self-check OK: 进程在跑（面板 $PORT）" >> "$LOGFILE"
	else
		echo "mdns self-check PENDING: 进程未运行，看 logread | grep mdns" >> "$LOGFILE"
	fi
) >/dev/null 2>&1 &

exit 0
