#!/bin/sh
# 40-daed.sh —— 首启启用并拉起 daed（NaiLink daed-router）
#
# daed 的 init 里是 config_get_bool enabled main enabled 0，默认 0 就直接 return，
# 所以既要 rc.d 里有 S99 链接（构建时由 ipk-to-overlay 按 START=99 自动建），
# 也要 /etc/config/daed 的 enabled=1（由 files/etc/config/daed 铺进去，这里再幂等兜底）。

LOG="/etc/config/uci-defaults-log.txt"
INIT="/etc/init.d/daed"

if [ ! -x "$INIT" ]; then
	echo "daed: $INIT 不存在，跳过" >> "$LOG"
	exit 0
fi

# 先把 dae 的 eBPF 依赖的 TC 模块拉起来。
# 缺 sch_ingress/act_bpf/cls_bpf 时，dae 的日志会停在 "Loading eBPF programs and maps into the kernel..."
# 然后直接跳过 "Loaded eBPF programs and maps" 就打印 Ready（静默失败），
# 现象是进程在跑、面板正常、但所有流量根本不进代理（连日志里都没有 outbound 记录）。
for _m in sch_ingress sch_clsact act_bpf cls_bpf veth; do
	modprobe "$_m" 2>/dev/null
done

# 预置库：覆盖层铺 /etc/daed/wing.db（gfw 分流 v30 + 阿里/自建 DoT 的 dns v8 + 节点/分组），
# 权限按现场收回 600。单网口形态下 05-netports.sh 会先把这个库删掉（没有 wg0）。
[ -f /etc/daed/wing.db ] && chmod 600 /etc/daed/wing.db

# 地理数据：覆盖层已预置 /etc/daed/geodata（含 data-<hash> 与 current 软链），
# 首启不需要联网下载，避免「没网就起不来、起不来就没网」的鸡生蛋问题。
#
# ⚠️ 权限必须是 700/600，否则 daed 直接 fatal "dae.Run: unsafe geodata receipt"
# （2026-12-17 刷机实测：同一份字节完全相同的数据，主路由 600/700 正常，镜像铺下来
#  变 644/755 就起不来；收紧后立刻 Ready）。所以要递归收紧，只 chmod 顶层目录不够。
if [ -d /etc/daed/geodata ]; then
	chmod 700 /etc/daed
	chmod 700 /etc/daed/geodata
	find /etc/daed/geodata -type d -exec chmod 700 {} + 2>/dev/null
	find /etc/daed/geodata -type f -exec chmod 600 {} + 2>/dev/null
fi

uci -q set daed.main.enabled='1'
uci -q commit daed

"$INIT" enable >/dev/null 2>&1
# 只置 enabled 并建 rc.d/S99 链接，不在这里强启：本脚本跑在 boot(START=10) 的
# uci-defaults 阶段，此时 network(START=20) 还没起来，wg0/br-lan 可能都还不存在，
# 这时候 dae 挂 BPF 会报 "no such device" 直接退出。交给 S99 自然启动更稳。
echo "daed: enabled=1（rc.d/S99 由 enable 保证，等 S99 自然启动，避免早期挂 BPF 失败）" >> "$LOG"

# 后台自检：boot 阶段（START=10）跑这里时 daed 是 S99 还没轮到，
# 所以等 45 秒再看进程，失败多半是 check 没过或缺内核二进制，日志里留痕。
(
	sleep 45
	# 光看进程不够：本次实测过「进程在跑但路由规则加载失败」的情形，
	# 必须日志里出现 Ready 才算内核/规则真的挂上。
	if ! pgrep -f '/usr/bin/daed run' >/dev/null 2>&1; then
		echo "daed: 自检失败，进程未起来（看 /var/log/daed/daed.log 或 Services > NaiLink 的兼容性检查）" >> "$LOG"
	elif [ -f /var/log/daed/daed.log ] && ! tail -n 80 /var/log/daed/daed.log | grep -q 'Loaded eBPF programs and maps'; then
		echo "daed: eBPF 未加载成功（log 缺 Loaded eBPF 行，通常是 TC 模块没上）；已尝试 modprobe 后重启 daed" >> "$LOG"
		/etc/init.d/daed restart >/dev/null 2>&1
	elif [ -f /var/log/daed/daed.log ] && tail -n 80 /var/log/daed/daed.log | grep -q 'msg=Ready'; then
		echo "daed: 自检 ok，进程在跑且规则已加载进内核（log 出现 Ready）" >> "$LOG"
	else
		echo "daed: 进程在跑但规则未加载成功（log 无 Ready，常见为 geosite/geoip 分类名不匹配）" >> "$LOG"
		[ -f /var/log/daed/daed.log ] && tail -n 6 /var/log/daed/daed.log | sed 's/^/daed log: /' >> "$LOG"
	fi
) &

exit 0
