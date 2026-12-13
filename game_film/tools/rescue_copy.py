"""Resumable chunked copy from a flaky drive. Logs slow or failed chunks.
python rescue_copy.py SRC DST [start_byte]"""
import os, sys, time
src, dst = sys.argv[1], sys.argv[2]
start = int(sys.argv[3]) if len(sys.argv) > 3 else 0
CH = 8 << 20
size = os.path.getsize(src)
fi = os.open(src, os.O_RDONLY); fo = os.open(dst, os.O_WRONLY | os.O_CREAT, 0o644)
off = start - start % CH; t0 = time.time(); done0 = off
bad = open(dst + ".badchunks.log", "a")
while off < size:
    n = min(CH, size - off); t = time.time()
    try:
        b = os.pread(fi, n, off)
        if len(b) != n: raise IOError(f"short read {len(b)}")
    except Exception as e:
        bad.write(f"{off} {n} {e}\n"); bad.flush(); b = b"\0" * n
    os.pwrite(fo, b, off); off += n
    dt = time.time() - t
    if dt > 20: bad.write(f"slow {off-n} {dt:.1f}s\n"); bad.flush()
    if (off // CH) % 16 == 0:
        el = time.time() - t0
        print(f"{off/2**20:.0f}/{size/2**20:.0f} MB  {(off-done0)/2**20/el:.1f} MB/s", flush=True)
os.ftruncate(fo, size); print("COPY DONE", flush=True)
