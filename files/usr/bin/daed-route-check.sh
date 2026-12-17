#!/bin/sh
# daed-route-check —— daed 分流巡检：保证「代理节点自身」是直连的
#
# 要保证的规则：dip(<节点IP>) -> direct
#
# 为什么必须有这条：daed 的分流最后是 `fallback: proxy`。代理节点自己那个 IP 不在任何
# 直连规则里时，路由器本机与局域网访问它的连接会被再送进代理，代理再从节点自己拨自己
# → 回环，所有新建连接超时（pppoe-wan 上连 SYN 都抓不到）。2026-12-17 现场症状：
# 节点面板打不开、smartdns 的 DoT 上游全挂、只看日志像「VPS 封了 IP」。
#
# 脚本做两件事：
#   1) 功能探测：curl 到节点 853 的 TCP 是否连上（time_connect 非 0 即通）
#   2) 规则纠正：库里没有这条规则就补回去（跟在 dip(geoip:private) -> direct 之后，
#      找不到锚点则插在 fallback: proxy 之前），补完重启 daed 让规则生效
#
# 环境变量（一般不用动，测试才用）：
#   DAED_DB       默认 /etc/daed/wing.db
#   DAED_NODE_IP  默认 138.2.114.220
#   DAED_NODE_HOST 默认 apt.3779393.xyz（只用于探测的 SNI/Host）
#
# 退出码：0 正常；1 已纠正；2 需要人工

DB="${DAED_DB:-/etc/daed/wing.db}"
NODE_IP="${DAED_NODE_IP:-138.2.114.220}"
NODE_HOST="${DAED_NODE_HOST:-apt.3779393.xyz}"
RULE="dip($NODE_IP) -> direct"
ANCHOR="dip(geoip:private) -> direct"
SQLITE=/usr/bin/sqlite3
LOG=/var/log/daed-route-check.log

log() { echo "$(date '+%Y-%m-%d %T') $*" >>"$LOG"; }

# 日志只留最近 200 行，避免无限增长
trim_log() {
	[ -f "$LOG" ] && [ "$(wc -l <"$LOG")" -gt 400 ] && tail -n 200 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
}

probe() {
	# 853 是 DoT：TCP 能连上但 TLS 会因 ALPN 被拒，这正是我们想要的「可达」信号，
	# 所以只看 time_connect，不看 curl 的退出码。
	curl -sS -k -o /dev/null --connect-timeout 5 \
		--resolve "$NODE_HOST:853:$NODE_IP" -w '%{time_connect}' "https://$NODE_HOST:853/" 2>/dev/null
}

[ -f "$DB" ] || { log "没有 $DB，退出"; exit 2; }
[ -x "$SQLITE" ] || { log "缺 sqlite3（opkg install sqlite3-cli），无法巡检"; exit 2; }

TC=$(probe)
case "$TC" in
	""|0|0.000000) REACH="否" ;;
	*) REACH="是" ;;
esac

ROUTING=$("$SQLITE" "$DB" "select routing from routings where id=1;" 2>/dev/null)
[ -n "$ROUTING" ] || { log "读不出 routings，退出（探测可达=$REACH）"; exit 2; }

if printf '%s' "$ROUTING" | grep -qF "$RULE"; then
	if [ "$REACH" = "是" ]; then
		log "规则在位，节点可达，无异常"
		trim_log
		exit 0
	fi
	log "规则在位但探测不可达（time_connect=$TC），需人工：检查 daed 运行状态与 DAE 日志"
	trim_log
	exit 2
fi

log "缺规则 [$RULE]（探测可达=$REACH），开始纠正"

SQL=/tmp/daed_route_fix.sql
if printf '%s' "$ROUTING" | grep -qF "$ANCHOR"; then
	cat >"$SQL" <<EOF
update routings set routing = replace(routing,
  '$ANCHOR',
  '$ANCHOR
$RULE'),
  version = version + 1
where id = 1;
EOF
elif printf '%s' "$ROUTING" | grep -qF "fallback: proxy"; then
	cat >"$SQL" <<EOF
update routings set routing = replace(routing,
  'fallback: proxy',
  '$RULE
fallback: proxy'),
  version = version + 1
where id = 1;
EOF
else
	log "库里的 routing 既没有锚点也没有 fallback 行，规则结构可能被改过，跳过（需人工）"
	trim_log
	exit 2
fi

"$SQLITE" "$DB" <"$SQL" 2>>"$LOG" || { log "写库失败，需人工"; rm -f "$SQL"; trim_log; exit 2; }
rm -f "$SQL"

NEW=$("$SQLITE" "$DB" "select routing from routings where id=1;" 2>/dev/null)
if printf '%s' "$NEW" | grep -qF "$RULE"; then
	log "写库成功，routing 已含 [$RULE]"
else
	log "写库后仍未读到规则，需人工"
	trim_log
	exit 2
fi

# 只有动的是现场库才重启 daed；用 DAED_DB 指向副本时只验逻辑
if [ "$DB" = "/etc/daed/wing.db" ]; then
	log "重启 daed 使新规则生效"
	/etc/init.d/daed restart >/dev/null 2>&1
	sleep 12
	TC2=$(probe)
	case "$TC2" in
		""|0|0.000000) log "纠正后仍不可达（time_connect=$TC2），需人工看 daed 日志" ;;
		*) log "纠正后再探测可达（time_connect=$TC2），完成" ;;
	esac
fi

trim_log
exit 1
