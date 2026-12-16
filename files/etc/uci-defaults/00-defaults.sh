#!/bin/sh
# 首启默认：时区、主机名、NTP。按自己的习惯改，或者整段删掉。
# ImageBuilder 会把 files/ 原样铺到根目录，uci-defaults 脚本首次开机执行一次，执行完自动删除。
# 注意：这里不要写死密码/密钥，仓库是公开的。要注入凭据走仓库 Secret + CI 渲染（后续需要再加）。

uci -q set system.@system[0].hostname='OpenWrt'
uci -q set system.@system[0].timezone='CST-8'
uci -q set system.@system[0].zonename='Asia/Shanghai'
uci -q set system.ntp.enabled='1'
uci -q set system.ntp.server='ntp.aliyun.com' 'cn.ntp.org.cn' 'ntp.tencent.com'
uci -q commit system

exit 0
