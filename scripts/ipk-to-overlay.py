#!/usr/bin/env python3
"""把 ipk 里的文件内容铺进 ImageBuilder 的文件覆盖层（files/FILES）。

为什么需要它：ImageBuilder 自带的 opkg 在这台 runner 上装到几十个包之后会稳定
Segmentation fault（崩点随清单移动，分批、去 verify-program、放开栈都没绕过）。
所以第三方包 / 个别官方包改为直接解包铺文件——不经过 opkg，也就不存在 opkg 崩的问题。
代价是 opkg 数据库里没有这些包的记录（不能 opkg 卸载/升级），对预装固件来说没有影响。

用法：
    python3 scripts/ipk-to-overlay.py --ipk a.ipk --overlay overlay/

ipk 有两种封装，这里都支持：标准 ar 归档（debian-binary / control.tar.gz / data.tar.gz）
和 immortalwrt 实际在用的 gzip-tar（tar.gz 里包着同样三个成员）。
"""
import argparse
import io
import os
import re
import sys
import tarfile

DATA_MEMBER = re.compile(r"^\.?/?data\.tar(\.(gz|xz|bz2|zst))?$")


def _unwrap(data):
    """把 ipk 字节流拆成 {成员名: 字节}；失败返回 None。"""
    if data.startswith(b"!<arch>\n"):
        out, pos = {}, 8
        while pos + 60 <= len(data):
            hdr = data[pos:pos + 60]
            raw_name = hdr[0:16].decode("utf-8", "replace").strip()
            name = raw_name.rstrip("/")
            if name.startswith("./"):
                name = name[2:]
            size = int(hdr[48:58].decode("ascii", "replace").strip() or 0)
            out[name] = data[pos + 60:pos + 60 + size]
            pos += 60 + size + (size % 2)
        return out
    try:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as t:
            return {
                (m.name[2:] if m.name.startswith("./") else m.name): t.extractfile(m).read()
                for m in t.getmembers() if m.isfile()
            }
    except tarfile.TarError:
        return None


def _extract_data(payload, dest):
    with tarfile.open(fileobj=io.BytesIO(payload), mode="r:*") as t:
        members = t.getmembers()
        for m in members:
            m.uid = m.gid = 0
            m.uname = m.gname = "root"
        kwargs = {"members": members}
        try:
            t.extractall(dest, filter="fully_trusted", **kwargs)
        except TypeError:
            t.extractall(dest, **kwargs)


def _sync_rc_d(dest):
    """按 init 脚本里的 START/STOP 建 /etc/rc.d 链接，等价于 opkg 的 postinst 做的事。"""
    init_dir = os.path.join(dest, "etc/init.d")
    if not os.path.isdir(init_dir):
        return []
    rc_dir = os.path.join(dest, "etc/rc.d")
    os.makedirs(rc_dir, exist_ok=True)
    made = []
    for name in sorted(os.listdir(init_dir)):
        path = os.path.join(init_dir, name)
        if not os.path.isfile(path):
            continue
        with open(path, "rb") as fh:
            text = fh.read().decode("utf-8", "replace")
        start = re.search(r"^START\s*=\s*(\d+)", text, re.M)
        stop = re.search(r"^STOP\s*=\s*(\d+)", text, re.M)
        target = os.path.join("..", "init.d", name)
        if start:
            link = os.path.join(rc_dir, "S%02d%s" % (int(start.group(1)), name))
            if not os.path.lexists(link):
                os.symlink(target, link)
                made.append(os.path.basename(link))
        if stop and int(stop.group(1)) != 0:
            link = os.path.join(rc_dir, "K%02d%s" % (int(stop.group(1)), name))
            if not os.path.lexists(link):
                os.symlink(target, link)
                made.append(os.path.basename(link))
    return made


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ipk", required=True)
    ap.add_argument("--overlay", required=True)
    args = ap.parse_args()

    with open(args.ipk, "rb") as fh:
        data = fh.read()
    members = _unwrap(data)
    if members is None:
        sys.exit("❌ 认不出 %s 的封装格式" % args.ipk)

    payload = None
    for name, body in members.items():
        if DATA_MEMBER.match(name):
            payload = body
            break
    if payload is None:
        sys.exit("❌ %s 里没找到 data.tar.*" % os.path.basename(args.ipk))

    os.makedirs(args.overlay, exist_ok=True)
    _extract_data(payload, args.overlay)
    links = _sync_rc_d(args.overlay)
    print("✅ %s → %s（rc.d 链接 %s）" % (
        os.path.basename(args.ipk), args.overlay, ", ".join(links) or "无"))


if __name__ == "__main__":
    main()
