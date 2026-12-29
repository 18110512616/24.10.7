#!/bin/sh
# 02-rootfs-owner.sh —— 首启纠正 overlay 根目录属主
#
# 现象（2026-12-18 在 192.168.1.10 现场）：`ls -ld /` 显示 `drwxr-xr-x 1 1234 1234`，
# 即 overlay 合并后的 / 继承了 upperdir 的属主（构建机 uid），而不是 root:root。
# 后果：凡是「以 root 执行前先校验路径链必须 root 所有」的组件都会直接报错，
# 典型报错形如 `Unsafe core parent directory: /` —— 面板显示「加载错误」，版本/构建
# 日期读不出，管理按钮一直是灰的（服务其实在正常跑）。历史上的 luci-app-lucky 就是
# 被这个问题卡住的（/usr/lib/lua/luci/lucky_core.lua 里 `must(root_managed(fs.lstat("/")))`），
# 所以这条 chown 保留为通用兜底。
#
# 属主只在 overlay upper 里，chown 会 copy-up 写进 upperdir，重启后保留；脚本可重复执行。

LOG="/etc/config/uci-defaults-log.txt"
log() { echo "[02-rootfs-owner] $(date '+%F %T') $*" >> "$LOG"; }

fixed=0
for p in / /overlay/upper; do
	[ -d "$p" ] || continue
	cur="$(stat -c '%u:%g' "$p" 2>/dev/null)"
	[ "$cur" = "0:0" ] && continue
	if chown 0:0 "$p" 2>/dev/null; then
		log "$p 属主 $cur -> 0:0"
		fixed=$((fixed + 1))
	else
		log "$p 属主 $cur 修正失败（只读或权限不足）"
	fi
done

[ "$fixed" -gt 0 ] && log "已修正 $fixed 个目录属主"

exit 0
