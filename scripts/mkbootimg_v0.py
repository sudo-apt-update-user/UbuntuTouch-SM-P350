#!/usr/bin/env python3
"""Minimal, zero-dependency Android boot image (header v0) packer for lk2nd/MSM8916."""
import argparse
import hashlib
import pathlib
import struct


def pad_page(data: bytes, page_size: int) -> bytes:
    rem = len(data) % page_size
    return data if rem == 0 else data + b"\x00" * (page_size - rem)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", required=True)
    ap.add_argument("--ramdisk", default="")
    ap.add_argument("--base", type=lambda x: int(x, 0), default=0x80000000)
    ap.add_argument("--pagesize", type=int, default=2048)
    ap.add_argument("--kernel_offset", type=lambda x: int(x, 0), default=0x00080000)
    ap.add_argument("--ramdisk_offset", type=lambda x: int(x, 0), default=0x02000000)
    ap.add_argument("--second_offset", type=lambda x: int(x, 0), default=0x00F00000)
    ap.add_argument("--tags_offset", type=lambda x: int(x, 0), default=0x01E00000)
    ap.add_argument("--cmdline", default="")
    ap.add_argument("--board", default="SM-P350")
    ap.add_argument("--seandroid", action="store_true")
    ap.add_argument("--output", "-o", required=True)
    args = ap.parse_args()

    kernel = pathlib.Path(args.kernel).read_bytes()
    ramdisk = pathlib.Path(args.ramdisk).read_bytes() if args.ramdisk else b""
    second = b""

    kaddr = args.base + args.kernel_offset
    raddr = args.base + args.ramdisk_offset
    saddr = args.base + args.second_offset
    taddr = args.base + args.tags_offset

    board = args.board.encode("ascii")[:15].ljust(16, b"\x00")
    cmd_bytes = args.cmdline.encode("ascii")
    if len(cmd_bytes) > 511:
        raise SystemExit("cmdline exceeds 511 bytes")
    cmdline = cmd_bytes.ljust(512, b"\x00")

    sha = hashlib.sha1()
    for blob in (kernel, ramdisk, second):
        sha.update(blob)
        sha.update(struct.pack("<I", len(blob)))
    img_id = sha.digest().ljust(32, b"\x00")

    hdr = struct.pack(
        "<8s10I16s512s32s1024s",
        b"ANDROID!",
        len(kernel), kaddr,
        len(ramdisk), raddr,
        len(second), saddr,
        taddr, args.pagesize,
        0, 0,
        board,
        cmdline,
        img_id,
        b"\x00" * 1024,
    )
    out = pad_page(hdr, args.pagesize) + pad_page(kernel, args.pagesize)
    if ramdisk:
        out += pad_page(ramdisk, args.pagesize)
    if args.seandroid:
        out += b"SEANDROIDENFORCE"
    pathlib.Path(args.output).write_bytes(out)
    print(f"[mkbootimg_v0] Wrote {args.output} ({len(out)} bytes; kernel={len(kernel)}, ramdisk={len(ramdisk)})")


if __name__ == "__main__":
    main()
