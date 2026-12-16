#!/bin/sh
# 30-lucky.sh —— 首启就把 Lucky 拉起来
#
# Lucky 的 init 脚本随 ipk 铺在 /etc/init.d/lucky（procd 托管，-cd /etc/config/lucky.daji），
# 配置目录也被整套 .lkcf 铺好了。这里只做两件事：确保 rc.d 链接存在（有些流程会把
# 自动建的链接丢掉），然后立刻启动一次，这样开机后不用等下一次重启就能进面板。
#
# 幂等：重复执行不会重复起进程，enable 遇到已有链接也是空操作。

LOGFILE="/etc/config/uci-defaults-log.txt"

if [ ! -x /etc/init.d/lucky ]; then
	echo "lucky: /etc/init.d/lucky 不存在，跳过" >> "$LOGFILE"
	exit 0
fi

# 配置目录缺失时 init 自己会 mkdir，这里先兜一层，避免首启时目录竞态
mkdir -p /etc/config/lucky.daji

# rc.d 链接：CI 铺 lucky 二进制时已经建好 /etc/rc.d/S96lucky，这里只在它缺失时补一条，
# 否则 enable 会再生成 S99lucky，同一次开机 96 与 99 各拉一次（procd 会收敛成一个进程，
# 但多一次 stop/start 没必要，也会让首启日志里出现两次启动记录）
if [ -e /etc/rc.d/S96lucky ] || [ -e /etc/rc.d/S99lucky ]; then
	echo "lucky: 已有开机链接，跳过 enable" >> "$LOGFILE"
else
	/etc/init.d/lucky enable 2>/dev/null && echo "lucky: enable 补建开机链接" >> "$LOGFILE"
fi
/etc/init.d/lucky restart 2>/dev/null || /etc/init.d/lucky start 2>/dev/null

echo "lucky: enabled + started, conf dir=/etc/config/lucky.daji" >> "$LOGFILE"

# 后台确认进程真的起来了（procd respawn 有延迟，别在首启瞬间判定失败）
(
	sleep 15
	if pgrep -f '/usr/bin/lucky' >/dev/null 2>&1; then
		echo "lucky self-check OK: 进程在跑" >> "$LOGFILE"
	else
		echo "lucky self-check PENDING: 进程未运行，看 logread | grep lucky" >> "$LOGFILE"
	fi
) >/dev/null 2>&1 &

exit 0
