#!/usr/bin/env python3
"""Сборка initrd-npu.img: main cpio из ents.pkl + /npuinit + /busybox, zstd."""
import argparse
import ctypes
import hashlib
import os
import pickle
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ORIG_INITRD = os.path.join(ROOT, "data", "bootfiles", "initrd.img")
PKL = os.path.join(ROOT, "data", "bootfiles", "ents.pkl")
BUSYBOX = os.path.join(ROOT, "data", "bootfiles", "busybox")
ZSTD_DLL = r"C:\Program Files\Git\mingw64\bin\libzstd.dll"
EARLY_PREFIX_LEN = 17411072


def cpio_entry(name, mode, uid, gid, nlink, mtime, data,
               devmaj=0, devmin=0, rdevmaj=0, rdevmin=0, ino=1):
    nb = name.encode("utf-8") + b"\0"
    hdr = b"070701" + b"".join(
        f"{x:08x}".encode()
        for x in (ino, mode, uid, gid, nlink, mtime, len(data),
                  devmaj, devmin, rdevmaj, rdevmin, len(nb), 0)
    )
    out = bytearray(hdr + nb)
    out += b"\0" * ((4 - len(out) % 4) % 4)
    out += data
    out += b"\0" * ((4 - len(out) % 4) % 4)
    return bytes(out)


def build_cpio(ents, script_path):
    script = open(script_path, "rb").read()
    busybox = open(BUSYBOX, "rb").read()
    # remove any old npuinit/busybox entries
    orig = [e for e in ents if e["name"] not in ("npuinit", "busybox")]
    # insert after first two entries (".", ".profile"), like previous build
    extra = [
        dict(name="npuinit", mode=0o100755, uid=0, gid=0, nlink=1, mtime=0,
             devmaj=0, devmin=0, rdevmaj=0, rdevmin=0, data=script),
        dict(name="busybox", mode=0o100755, uid=0, gid=0, nlink=1, mtime=0,
             devmaj=0, devmin=0, rdevmaj=0, rdevmin=0, data=busybox),
    ]
    items = orig[:2] + extra + orig[2:]
    out = bytearray()
    for i, e in enumerate(items, 1):
        out += cpio_entry(e["name"], e["mode"], e["uid"], e["gid"], e["nlink"],
                          e["mtime"], e["data"], e.get("devmaj", 0), e.get("devmin", 0),
                          e.get("rdevmaj", 0), e.get("rdevmin", 0), i)
    # trailer (as in original: nlink=1)
    out += cpio_entry("TRAILER!!!", 0, 0, 0, 1, 0, b"", ino=len(items) + 1)
    return bytes(out)


def zstd_compress(data, level=3):
    lib = ctypes.CDLL(ZSTD_DLL)
    lib.ZSTD_compressBound.argtypes = [ctypes.c_size_t]
    lib.ZSTD_compressBound.restype = ctypes.c_size_t
    lib.ZSTD_compress.argtypes = [ctypes.c_void_p, ctypes.c_size_t,
                                  ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
    lib.ZSTD_compress.restype = ctypes.c_size_t
    lib.ZSTD_isError.argtypes = [ctypes.c_size_t]
    lib.ZSTD_isError.restype = ctypes.c_uint
    bound = lib.ZSTD_compressBound(len(data))
    src = ctypes.create_string_buffer(data, len(data))
    dst = ctypes.create_string_buffer(bound)
    r = lib.ZSTD_compress(dst, bound, src, len(data), level)
    if lib.ZSTD_isError(r):
        raise RuntimeError("zstd compress failed")
    return dst.raw[:r]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--script", default=os.path.join(ROOT, "data", "npuinit", "npuinit"))
    ap.add_argument("--cpio", default=os.path.join(ROOT, "build", "main-new.cpio"))
    ap.add_argument("--out", default=os.path.join(ROOT, "data", "bootfiles", "initrd-npu.img"))
    ap.add_argument("--level", type=int, default=3)
    args = ap.parse_args()

    ents = pickle.load(open(PKL, "rb"))
    cpio = build_cpio(ents, args.script)
    os.makedirs(os.path.dirname(args.cpio), exist_ok=True)
    with open(args.cpio, "wb") as f:
        f.write(cpio)
    print(f"cpio ok: {len(cpio)} bytes, md5 {hashlib.md5(cpio).hexdigest()}")

    # verify device nodes
    for name, want in [("dev/null", (1, 3)), ("dev/console", (5, 1))]:
        # simple parse lookup
        o = 0
        found = None
        while o + 110 <= len(cpio):
            if cpio[o:o + 6] not in (b"070701", b"070702"):
                break
            hdr = cpio[o:o + 110]
            f = [int(hdr[6 + k * 8:14 + k * 8], 16) for k in range(13)]
            fsize, namesize = f[6], f[11]
            nm = cpio[o + 110:o + 110 + namesize - 1].decode()
            o += 110 + namesize
            o = (o + 3) & ~3
            data = cpio[o:o + fsize]
            o += fsize
            o = (o + 3) & ~3
            if nm == name:
                found = (f[9], f[10])
                break
            if nm == "TRAILER!!!":
                break
        assert found == want, (name, found, want)
    print("device nodes verified")

    orig = open(ORIG_INITRD, "rb").read()
    assert len(orig) >= EARLY_PREFIX_LEN
    assert orig[EARLY_PREFIX_LEN:EARLY_PREFIX_LEN + 4] == b"(\xb5/\xfd"
    print("compressing...")
    comp = zstd_compress(cpio, args.level)
    print(f"zstd ok: {len(comp)} bytes")
    img = orig[:EARLY_PREFIX_LEN] + comp
    with open(args.out, "wb") as f:
        f.write(img)
    print(f"final: {os.path.getsize(args.out)} bytes ({os.path.getsize(args.out)/1048576:.2f} MiB) md5 {hashlib.md5(img).hexdigest()}")


if __name__ == "__main__":
    main()
