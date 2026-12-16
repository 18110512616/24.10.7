#!/usr/bin/env python3
"""把第三方 .ipk 统一成 opkg 认的格式，并生成仓库索引。

背景：有的第三方 ipk 是「gzip 压缩的 tar」（内含 debian-binary / control.tar.gz / data.tar.gz），
而 opkg 的本地仓库更稳妥的是标准 ar 归档。这里做两件事：

  ipk-normalize.py file.ipk ...         # 就地把 gzip-tar 的 ipk 重写成 ar 归档
  ipk-normalize.py --index DIR          # 扫描 DIR 下所有 ipk，生成 DIR/Packages 与 Packages.gz

只依赖标准库。
"""
import argparse
import gzip
import io
import os
import sys
import tarfile

AR_HDR = "!<arch>\n"


def _is_ar(blob: bytes) -> bool:
    return blob[:8] == AR_HDR.encode()


def _read_ar(blob: bytes) -> dict:
    """读出 ar 归档里的成员：name -> bytes"""
    members = {}
    pos = 8
    while pos + 60 <= len(blob):
        hdr = blob[pos:pos + 60]
        name = hdr[0:16].decode("utf-8", "replace").strip().rstrip("/")
        size = int(hdr[48:58].decode().strip() or 0)
        data = blob[pos + 60:pos + 60 + size]
        members[name] = data
        pos += 60 + size + (size % 2)
    return members


def _read_tar_ipk(blob: bytes) -> dict:
    """读出 gzip-tar 形式 ipk 的三个成员"""
    raw = gzip.decompress(blob) if blob[:2] == b"\x1f\x8b" else blob
    members = {}
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as tf:
        for m in tf.getmembers():
            if not m.isfile():
                continue
            key = m.name.lstrip("./")
            members[key] = tf.extractfile(m).read()
    return members


def _write_ar(members: dict, order=("debian-binary", "control.tar.gz", "data.tar.gz")) -> bytes:
    out = [AR_HDR.encode()]
    names = [n for n in order if n in members] + [n for n in members if n not in order]
    for name in names:
        data = members[name]
        hdr = "{:<16}{:<12}{:<6}{:<6}{:<8}{:<10}`\n".format(
            name, "0", "0", "0", "100644", str(len(data))
        )
        out.append(hdr.encode())
        out.append(data)
        if len(data) % 2:
            out.append(b"\n")
    return b"".join(out)


def normalize(path: str) -> str:
    """返回处理结果描述：ar / gz-tar->ar / 未知"""
    with open(path, "rb") as f:
        blob = f.read()
    if _is_ar(blob):
        return "ar"
    if blob[:2] == b"\x1f\x8b" or blob[:3] == b"\xfd7zXZ"[0:3]:
        members = _read_tar_ipk(blob)
        if "control.tar.gz" not in members and "control.tar.xz" not in members:
            raise SystemExit(f"❌ {path}: 解出来没有 control.tar.*，不是 ipk")
        # 若 control 是 xz，opkg 也认，原样保留；只是成员名可能不同
        with open(path, "wb") as f:
            f.write(_write_ar(members))
        return "gz-tar->ar"
    raise SystemExit(f"❌ {path}: 无法识别的格式")


def control_of(path: str) -> str:
    with open(path, "rb") as f:
        blob = f.read()
    members = _read_ar(blob) if _is_ar(blob) else _read_tar_ipk(blob)
    ctl = members.get("control.tar.gz") or members.get("control.tar.xz")
    if ctl is None:
        for k, v in members.items():
            if k.startswith("control.tar"):
                ctl = v
                break
    if ctl is None:
        raise SystemExit(f"❌ {path}: 找不到 control.tar.*")
    if ctl[:2] == b"\x1f\x8b":
        raw = gzip.decompress(ctl)
    else:
        raw = ctl  # 交给 tarfile 处理 xz/未压缩
    mode = "r:xz" if ctl[0:1] == b"\xfd" else "r:"
    with tarfile.open(fileobj=io.BytesIO(raw), mode=mode) as tf:
        for m in tf.getmembers():
            if m.isfile() and os.path.basename(m.name) == "control":
                return tf.extractfile(m).read().decode("utf-8", "replace")
    raise SystemExit(f"❌ {path}: control 文件缺失")


def build_index(directory: str) -> None:
    fields = [
        "Package", "Version", "Depends", "Provides", "Conflicts", "Replaces",
        "Architecture", "Section", "Priority", "Installed-Size", "Maintainer",
        "Source", "SourceName", "License", "Description", "URL",
    ]
    stanzas = []
    for name in sorted(os.listdir(directory)):
        if not name.endswith(".ipk"):
            continue
        path = os.path.join(directory, name)
        text = control_of(path)
        kv = {}
        cur = None
        for line in text.splitlines():
            if line.startswith(" ") and cur:
                kv[cur] += "\n" + line
                continue
            if ":" in line:
                k, _, v = line.partition(":")
                cur = k.strip()
                kv[cur] = v.strip()
        kv["Filename"] = name
        kv["Size"] = str(os.path.getsize(path))
        out = []
        for f in fields:
            if f in kv and kv[f] != "":
                out.append(f"{f}: {kv[f]}")
        stanzas.append("\n".join(out))
        print(f"  索引加入 {kv.get('Package')} {kv.get('Version')} ({kv.get('Architecture')})")
    index = "\n\n".join(stanzas) + "\n"
    with open(os.path.join(directory, "Packages"), "w") as f:
        f.write(index)
    with open(os.path.join(directory, "Packages.gz"), "wb") as f:
        f.write(gzip.compress(index.encode(), 9))
    print(f"✅ 生成 {directory}/Packages（{len(stanzas)} 个包）")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*", help="要规范化的 ipk 文件")
    ap.add_argument("--index", metavar="DIR", help="生成该目录的 Packages 索引")
    args = ap.parse_args()
    if args.index:
        build_index(args.index)
        return
    if not args.paths:
        ap.error("要么给 ipk 文件，要么用 --index DIR")
    for p in args.paths:
        print(f"{p}: {normalize(p)}")


if __name__ == "__main__":
    main()
