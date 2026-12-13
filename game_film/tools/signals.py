"""Per-frame signals for play detection: motion, scene change, whistle-band audio.
Usage: python signals.py VIDEO OUT.npz [--fps 10]"""
import sys, subprocess, numpy as np, argparse
p = argparse.ArgumentParser(); p.add_argument("video"); p.add_argument("out"); p.add_argument("--fps", type=float, default=10); p.add_argument("--ss", type=float, default=0); p.add_argument("--to", type=float, default=0)
a = p.parse_args()
RNG = ["-ss", str(a.ss)] + (["-to", str(a.to)] if a.to else [])
FF = __import__("os").path.join(__import__("os").path.dirname(__file__), "..", "bin", "ffmpeg")
W, H = 256, 144
vp = subprocess.Popen([FF, "-v", "error", *RNG, "-i", a.video, "-an", "-vf", f"fps={a.fps},scale={W}:{H},format=gray",
                       "-f", "rawvideo", "-"], stdout=subprocess.PIPE, bufsize=W*H*64)
motion, cut, bright, thumbs = [], [], [], []
prev = None; prevh = None; i = 0
while True:
    buf = vp.stdout.read(W*H)
    if len(buf) < W*H: break
    f = np.frombuffer(buf, np.uint8).reshape(H, W).astype(np.int16)
    h = np.histogram(f, 32, (0, 256))[0] / (W*H)
    if prev is None: motion.append(0); cut.append(0)
    else:
        motion.append(float(np.abs(f - prev).mean()))
        cut.append(float(np.abs(h - prevh).sum()))
    bright.append(float(f.mean()))
    if i % int(a.fps) == 0: thumbs.append(f[::2, ::2].astype(np.uint8))  # 1/s 128x72
    prev, prevh = f, h; i += 1
    if i % 6000 == 0: print(f"video {i/a.fps/60:.1f} min", flush=True)
# audio: whistle band (2.8-4.8 kHz) energy vs broadband, at fps rate
SR = 16000; hop = int(SR / a.fps)
ap = subprocess.run([FF, "-v", "error", *RNG, "-i", a.video, "-vn", "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"], stdout=subprocess.PIPE)
x = np.frombuffer(ap.stdout, np.int16).astype(np.float32) / 32768
n = len(x) // hop; X = x[:n*hop].reshape(n, hop)
spec = np.abs(np.fft.rfft(X * np.hanning(hop), axis=1)); fr = np.fft.rfftfreq(hop, 1/SR)
band = spec[:, (fr > 2800) & (fr < 4800)]
# whistle = tonal: peak in band much above band median, plus band energy share
tonal = band.max(1) / (np.median(band, 1) + 1e-6)
share = (band**2).sum(1) / ((spec**2).sum(1) + 1e-9)
rms = np.sqrt((X**2).mean(1))
np.savez_compressed(a.out, fps=a.fps, t0=a.ss, motion=np.array(motion), cut=np.array(cut), bright=np.array(bright),
                    thumbs=np.array(thumbs), tonal=tonal, share=share, rms=rms)
print("done", len(motion), "frames", n, "audio hops")
