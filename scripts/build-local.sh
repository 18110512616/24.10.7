#!/bin/bash
# 本地/云主机出包脚本：和 CI 同一个流程，方便先在本机验一遍包清单再推。
# 用法：
#   ./scripts/build-local.sh              # 默认 immortalwrt 24.10.7 x86/64 generic
#   DISTRO=openwrt VER=24.10.7 TGT=x86/64 PROFILE=generic ROOTFS=1024 ./scripts/build-local.sh
# 依赖：curl、zstd、tar、make、gcc（IB 只在解包时需要 host 工具，编译在容器里也行）
set -euo pipefail

DISTRO="${DISTRO:-immortalwrt}"
VER="${VER:-24.10.7}"
TGT="${TGT:-x86/64}"
PROFILE="${PROFILE:-generic}"
ROOTFS="${ROOTFS:-}"
EXTRA="${EXTRA:-}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${CACHE:-$HOME/.cache/ib}"
SUFFIX=$(printf '%s' "$TGT" | tr '/' '-')
FILE="${DISTRO}-imagebuilder-${VER}-${SUFFIX}.Linux-x86_64.tar.zst"
BASE="https://downloads.${DISTRO}.org/releases/${VER}/targets/${TGT}"

mkdir -p "$CACHE"
if [ ! -f "$CACHE/$FILE" ]; then
  echo "== 下载 $BASE/$FILE"
  curl -fL --retry 3 -o "$CACHE/$FILE" "$BASE/$FILE"
fi
curl -fsSL --retry 3 -o "$CACHE/sha256sums" "$BASE/sha256sums"
EXPECT=$(grep -E "  ${FILE}\$| ${FILE}\$" "$CACHE/sha256sums" | awk '{print $1}' | head -1)
ACTUAL=$(sha256sum "$CACHE/$FILE" | awk '{print $1}')
[ "$EXPECT" = "$ACTUAL" ] || { echo "❌ sha256 不匹配"; exit 1; }
echo "✅ sha256 校验通过"

WORK="$ROOT/.ib/$VER"
rm -rf "$WORK"; mkdir -p "$WORK"
tar --zstd -xf "$CACHE/$FILE" -C "$WORK"
IB=$(find "$WORK" -maxdepth 1 -type d -name '*imagebuilder*' | head -1)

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
