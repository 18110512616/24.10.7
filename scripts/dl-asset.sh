#!/usr/bin/env bash
# 第三方资产下载（供 workflow source）。用法：dl_asset <url> <输出路径>
#
# 策略：先直连，失败再走 API。
#   - 公开库：github.com 的 /releases/... 路径可以直接下载（会 302 到
#     objects.githubusercontent.com），不需要 token，也不消耗 API 配额。
#   - 私有库：web 路径对任何身份都恒 404，只能走 API 的 release assets 端点，
#     并且必须带 Accept: application/octet-stream 才拿得到文件。
#   - 支持 /releases/latest/download/<file>，按「最新正式版」解析，实现跟随最新版本。
#
# 依赖：curl、python3；DL_TOKEN 仅私有库兜底时需要（公开库不设也能跑）。
dl_asset() {
  _url="$1"; _out="$2"

  # 1) 先试直连（公开库走这条就够了）
  if [ -n "$_url" ] && curl -fsSL --retry 3 --retry-delay 2 -o "$_out" "$_url" 2>/dev/null; then
    echo "  -> 直连下载成功（公开库）"
    return 0
  fi

  # 2) 直连失败 → 走 API（私有库或特殊网络）
  : "${DL_TOKEN:?直连失败，且 DL_TOKEN 未设置，无法走 API 兜底}"
  _tag=""
  case "$_url" in
    https://github.com/*/releases/latest/download/*)
      _repo=$(printf '%s' "$_url" | sed -E 's|https://github.com/([^/]+/[^/]+)/releases/latest/download/.*|\1|')
      _name=$(basename "$_url")
      _json=$(curl -fsSL -H "Authorization: Bearer $DL_TOKEN" \
                "https://api.github.com/repos/$_repo/releases/latest") \
        || { echo "❌ 取 $_repo 的 latest release 失败"; return 1; }
      ;;
    https://github.com/*/releases/download/*)
      _repo=$(printf '%s' "$_url" | sed -E 's|https://github.com/([^/]+/[^/]+)/releases/download/.*|\1|')
      _tag=$(printf '%s' "$_url" | sed -E 's|.*/releases/download/([^/]+)/.*|\1|')
      _name=$(basename "$_url")
      _json=$(curl -fsSL -H "Authorization: Bearer $DL_TOKEN" \
                "https://api.github.com/repos/$_repo/releases/tags/$_tag") \
        || { echo "❌ 取 $_repo 的 tag=$_tag 失败（tag 名拼错、tag 不存在，或 token 无权限）"; return 1; }
      ;;
    *)
      echo "❌ 下载失败：$_url"
      return 1
      ;;
  esac

  _aid=$(printf '%s' "$_json" | python3 -c \
           'import sys,json;d=json.load(sys.stdin);print(next(a["id"] for a in d["assets"] if a["name"]==sys.argv[1]))' "$_name" 2>/dev/null) \
    || { echo "❌ 该 release 里没有名为 $_name 的资产"; return 1; }
  echo "  -> API asset ${_repo} ${_tag:-latest} id=${_aid}"
  curl -fL --retry 3 -H "Authorization: Bearer $DL_TOKEN" \
       -H "Accept: application/octet-stream" -o "$_out" \
       "https://api.github.com/repos/$_repo/releases/assets/$_aid"
}
