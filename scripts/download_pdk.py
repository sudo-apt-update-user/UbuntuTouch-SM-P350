#!/usr/bin/env python3
"""Fast parallel HTTP range downloader with resume support."""
import concurrent.futures
import os
import sys
import time
import urllib.request

URL = sys.argv[1]
DEST = sys.argv[2]
WORKERS = int(sys.argv[3]) if len(sys.argv) > 3 else 8
CHUNK_SIZE = 16 * 1024 * 1024  # 16 MiB chunks


def get_remote_size(url: str) -> int:
    req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "UbuntuTouch-SM-P350/1.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return int(resp.headers["Content-Length"])


def download_chunk(args):
    idx, start, end, part_path = args
    expected = end - start + 1
    if os.path.exists(part_path) and os.path.getsize(part_path) == expected:
        return expected
    for attempt in range(5):
        try:
            req = urllib.request.Request(
                URL,
                headers={
                    "Range": f"bytes={start}-{end}",
                    "User-Agent": "UbuntuTouch-SM-P350/1.0",
                },
            )
            tmp_path = part_path + ".tmp"
            written = 0
            with urllib.request.urlopen(req, timeout=60) as resp, open(tmp_path, "wb") as out:
                while True:
                    buf = resp.read(256 * 1024)
                    if not buf:
                        break
                    out.write(buf)
                    written += len(buf)
            if written != expected:
                raise IOError(f"chunk {idx} short read: {written} != {expected}")
            os.replace(tmp_path, part_path)
            return written
        except Exception as e:
            if attempt == 4:
                raise
            time.sleep(2 * (attempt + 1))


def main():
    os.makedirs(os.path.dirname(os.path.abspath(DEST)), exist_ok=True)
    total = get_remote_size(URL)
    if os.path.exists(DEST) and os.path.getsize(DEST) == total:
        print(f"[download] Already complete: {DEST} ({total / (1024**3):.2f} GiB)", flush=True)
        return

    parts_dir = DEST + ".parts"
    os.makedirs(parts_dir, exist_ok=True)
    tasks = []
    idx = 0
    for start in range(0, total, CHUNK_SIZE):
        end = min(start + CHUNK_SIZE - 1, total - 1)
        part_path = os.path.join(parts_dir, f"part_{idx:05d}")
        tasks.append((idx, start, end, part_path))
        idx += 1

    print(
        f"[download] Fetching {total / (1024**3):.2f} GiB in {len(tasks)} chunks ({WORKERS} parallel streams)...",
        flush=True,
    )
    t0 = time.time()
    done_bytes = 0
    last_print = 0.0

    with concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS) as ex:
        for sz in ex.map(download_chunk, tasks):
            done_bytes += sz
            now = time.time()
            if now - last_print >= 5.0 or done_bytes == total:
                elapsed = max(now - t0, 0.1)
                mb_s = (done_bytes / (1024 * 1024)) / elapsed
                pct = 100.0 * done_bytes / total
                eta = (total - done_bytes) / max(done_bytes / elapsed, 1.0)
                print(
                    f"[download] {pct:5.1f}% ({done_bytes / (1024**2):.0f}/{total / (1024**2):.0f} MiB) "
                    f"@ {mb_s:.1f} MiB/s | ETA {eta:.0f}s",
                    flush=True,
                )
                last_print = now

    print(f"[download] Assembling {DEST}...", flush=True)
    tmp_dest = DEST + ".assembling"
    with open(tmp_dest, "wb") as out:
        for _, _, _, part_path in tasks:
            with open(part_path, "rb") as inp:
                while True:
                    buf = inp.read(4 * 1024 * 1024)
                    if not buf:
                        break
                    out.write(buf)
            os.remove(part_path)
    os.rmdir(parts_dir)
    os.replace(tmp_dest, DEST)
    print(f"[download] Done in {time.time() - t0:.1f}s -> {DEST}", flush=True)


if __name__ == "__main__":
    main()
