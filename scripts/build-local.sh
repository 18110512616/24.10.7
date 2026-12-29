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
mkdir -p "$IB/packages" /tmp/tp
# 裸二进制类第三方包（mdns-core）跟 CI 一样走覆盖层直铺，不打 ipk
OV="$WORK/overlay"
rm -rf "$OV" && mkdir -p "$OV"
while read -r name url kind; do
  [ -n "${url:-}" ] || continue
  f="/tmp/tp/$(basename "$url")"
  echo "   $name <- $url"
  if [ -n "$DL_TOKEN" ]; then
    curl -fL --retry 3 -H "Authorization: Bearer $DL_TOKEN" -o "$f" "$url"
  else
    curl -fL --retry 3 -o "$f" "$url"
  fi
  case "${kind:-ipk}" in
    mdns-core)
      # mdns 只发裸 ELF；init 与 LuCI 入口页取自 pkg/mdns/data。
      # /etc/config/mdns 与首启脚本 30-mdns.sh 在 files/ 里，由下面的 FILES 覆盖层铺（与 CI 一致）。
      mkdir -p "$OV/usr/bin" "$OV/etc/rc.d"
      install -m 755 "$f" "$OV/usr/bin/mdns"
      cp -a "$ROOT/pkg/mdns/data/." "$OV/"
      chmod 755 "$OV/etc/init.d/mdns"
      ln -sf ../init.d/mdns "$OV/etc/rc.d/S95mdns"
      echo "   mdns 二进制已铺入本地覆盖层"
      ;;
    *)
      cp "$f" "$IB/packages/$(basename "$f")"
      ;;
  esac
done < <(sed -e 's/#.*//' "$ROOT/thirdparty.txt" | awk 'NF>=2')
if compgen -G "$IB/packages/*.ipk" > /dev/null; then
  python3 "$ROOT/scripts/ipk-normalize.py" "$IB"/packages/*.ipk
  # 本地仓库没有 usign 签名，关掉签名校验，否则 opkg 会整段拒绝 file:packages（表现为 Unknown package）
  sed -i '/^option check_signature/d' "$IB/repositories.conf"
  python3 "$ROOT/scripts/ipk-normalize.py" --index "$IB/packages"
  # 索引要比 ipk 新，避免 package_reload 重建成没签名的一份
  sleep 1
  touch "$IB/packages/Packages" "$IB/packages/Packages.gz"
else
  echo "   第三方清单为空，跳过"
fi

PKGS=$(sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$ROOT/packages.txt" | grep -v '^$' | paste -sd ' ' -)
echo "== 包清单: $PKGS"

# 覆盖层 = 第三方裸文件（overlay）+ 仓库 files/（后者优先，能覆盖默认配置）
WR="$WORK/wr-files"
rm -rf "$WR" && mkdir -p "$WR"
[ -d "$OV" ] && cp -a "$OV/." "$WR/"
cp -a "$ROOT/files/." "$WR/"

cd "$IB"
make image \
  PROFILE="$PROFILE" \
  PACKAGES="$PKGS" \
  FILES="$WR" \
  BIN_DIR="$ROOT/dist" \
  ${ROOTFS:+ROOTFS_PARTSIZE=$ROOTFS} \
  ${EXTRA:+EXTRA_IMAGE_NAME=$EXTRA}

echo "== 产物："
ls -lh "$ROOT/dist/targets/$SUFFIX"/ 2>/dev/null || ls -lh "$ROOT/dist"
