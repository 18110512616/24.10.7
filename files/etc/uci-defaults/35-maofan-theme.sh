#!/bin/sh
# 35-maofan-theme.sh —— 首启把 LuCI 默认主题切成 MaoFan
#
# 为什么单独写：luci-theme-maofan 的 /etc/uci-defaults/30-luci-theme-maofan 只做
#   uci -q set luci.themes.Maofan=/luci-static/maofan && uci commit luci
# 即「注册」主题，不激活（上游有意保留用户当前选择）。固件要开箱就是 MaoFan，得显式设。
#
# 幂等：已有值就跳过；主题静态目录不在（包没铺成功）就不改，免得出白屏。

LOG="/etc/config/uci-defaults-log.txt"
BASE="/luci-static/maofan"

if [ -d "/www$BASE" ]; then
	uci -q set "luci.themes.Maofan=$BASE"
	uci -q set luci.main.mediaurlbase="$BASE"
	uci -q commit luci
	echo "theme: 默认主题已切为 MaoFan（$BASE）" >> "$LOG"
else
	echo "theme: 缺 /www$BASE（主题包没铺进来），保持原主题" >> "$LOG"
fi
exit 0
