#!/bin/bash
# 本地/云主机出包脚本：和 CI 同一套流程，方便先在本机验一遍包清单再推。
# 用法：
#   ./scripts/build-local.sh
#   DISTRO=openwrt VER=24.10.7 TGT=x86/64 PROFILE=generic ROOTFS=1024 ./scripts/build-local.sh
# 依赖：curl、tar、make、python3（解 zstd 用 python 的 zstandard 模块，没装就自动跳过用系统 zstd）
set -euo pipefail

DISTRO="${DISTRO:-immortalwrt}"
VER="${VER:-24.10.7}"
TGT="${TGT:-x86/64}"
PROFILE="${PROFILE:-generic}"
ROOTFS="${ROOTFS:-1024}"
EXTRA="${EXTRA:-}"
DL_TOKEN="${DL_TOKEN:-}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/ib}"
SUFFIX=$(printf '%s' "$TGT" | tr '/' '-')
FILE="${DISTRO}-imagebuilder-${VER}-${SUFFIX}.Linux-x86_64.tar.zst"
BASE="https://downloads.${DISTRO}.org/releases/${VER}/targets/${TGT}"

mkdir -p "$CACHE"
if [ ! -f "$CACHE/$FILE" ]; then
  echo "== 下载 $FILE"
  curl -fL --retry 3 -o "$CACHE/$FILE" "$BASE/$FILE"
fi
curl -fsSL --retry 3 -o "$CACHE/sha256sums" "$BASE/sha256sums"
EXPECT=$(awk -v f="$FILE" '$2==f || $2=="*"f {print $1; exit}' "$CACHE/sha256sums")
ACTUAL=$(sha256sum "$CACHE/$FILE" | awk '{print $1}')
[ "$EXPECT" = "$ACTUAL" ] || { echo "❌ sha256 不匹配"; exit 1; }
echo "✅ sha256 校验通过"

WORK="$ROOT/.ib/$VER"
rm -rf "$WORK"; mkdir -p "$WORK"
if command -v zstd >/dev/null 2>&1; then
  tar --zstd -xf "$CACHE/$FILE" -C "$WORK"
else
  python3 - "$CACHE/$FILE" "$WORK/ib.tar" <<'PY'
import sys, zstandard
src, dst = sys.argv[1], sys.argv[2]
with open(src, 'rb') as fi, open(dst, 'wb') as fo:
    zstandard.ZstdDecompressor().copy_stream(fi, fo)
PY
  tar -xf "$WORK/ib.tar" -C "$WORK"
  rm -f "$WORK/ib.tar"
fi
IB=$(find "$WORK" -maxdepth 1 -type d -name '*imagebuilder*' | head -1)

echo "== 并入第三方包"
mkdir -p "$IB/packages"
while read -r name url; do
  [ -n "${url:-}" ] || continue
  out="$IB/packages/$(basename "$url")"
  echo "   $name <- $url"
  if [ -n "$DL_TOKEN" ]; then
    curl -fL --retry 3 -H "Authorization: Bearer $DL_TOKEN" -o "$out" "$url"
  else
    curl -fL --retry 3 -o "$out" "$url"
  fi
done < <(sed -e 's/#.*//' "$ROOT/thirdparty.txt" | awk 'NF>=2')
if compgen -G "$IB/packages/*.ipk" > /dev/null; then
  python3 "$ROOT/scripts/ipk-normalize.py" "$IB"/packages/*.ipk
  python3 "$ROOT/scripts/ipk-normalize.py" --index "$IB/packages"
else
  echo "   第三方清单为空，跳过"
fi

PKGS=$(sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$ROOT/packages.txt" | grep -v '^$' | paste -sd ' ' -)
echo "== 包清单: $PKGS"

cd "$IB"
make image \
  PROFILE="$PROFILE" \
  PACKAGES="$PKGS" \
  FILES="$ROOT/files" \
  BIN_DIR="$ROOT/dist" \
  ${ROOTFS:+ROOTFS_PARTSIZE=$ROOTFS} \
  ${EXTRA:+EXTRA_IMAGE_NAME=$EXTRA}

echo "== 产物："
ls -lh "$ROOT/dist/targets/$SUFFIX"/ 2>/dev/null || ls -lh "$ROOT/dist"
