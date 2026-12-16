#!/usr/bin/env bash
# 第三方资产下载（供 workflow source）。用法：dl_asset <url> <输出路径>
#
# 本仓是私有库，github.com 的 /releases/download/<tag>/<file> 这条 web 路径
# 对任何身份都恒返回 404（Bearer、Basic 都试过），只能走 API 的 release assets
# 端点，并且必须带 Accept: application/octet-stream 才拿得到文件。
# 公开库匿名也能下，带 token 走同一条路径同样可用。
#
# 依赖：DL_TOKEN（环境变量）、curl、python3。
dl_asset() {
  _url="$1"; _out="$2"
  : "${DL_TOKEN:?DL_TOKEN 未设置}"
  case "$_url" in
    https://github.com/*/releases/download/*)
      _repo=$(printf '%s' "$_url" | sed -E 's|https://github.com/([^/]+/[^/]+)/releases/download/.*|\1|')
      _tag=$(printf '%s' "$_url" | sed -E 's|.*/releases/download/([^/]+)/.*|\1|')
      _name=$(basename "$_url")
      _json=$(curl -fsSL -H "Authorization: Bearer $DL_TOKEN" \
                "https://api.github.com/repos/$_repo/releases/tags/$_tag") \
        || { echo "❌ 取 $_repo 的 tag=$_tag 失败（tag 名拼错、tag 不存在，或 token 无权限）"; return 1; }
      _aid=$(printf '%s' "$_json" | python3 -c \
               'import sys,json;d=json.load(sys.stdin);print(next(a["id"] for a in d["assets"] if a["name"]==sys.argv[1]))' "$_name" 2>/dev/null) \
        || { echo "❌ tag=$_tag 里没有名为 $_name 的资产"; return 1; }
      echo "  -> API asset ${_repo} tag=${_tag} id=${_aid}"
      curl -fL --retry 3 -H "Authorization: Bearer $DL_TOKEN" \
           -H "Accept: application/octet-stream" -o "$_out" \
           "https://api.github.com/repos/$_repo/releases/assets/$_aid"
      ;;
    *)
      curl -fL --retry 3 --retry-delay 2 -o "$_out" "$_url"
      ;;
  esac
}
