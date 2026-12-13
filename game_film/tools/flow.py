"""Player-motion signal with camera motion removed.
Dense optical flow at 320x180, 10 fps. Camera pan/zoom is fit as an affine
model on the flow field (robust), subtracted, and the 97th percentile of the
residual speed inside the green field area is kept: high when players run,
low pre-snap and while walking to the huddle.
python flow.py VIDEO OUT.npz --ss S --to T"""
import argparse, os, subprocess, numpy as np, cv2

p = argparse.ArgumentParser(); p.add_argument("video"); p.add_argument("out")
p.add_argument("--ss", type=float, default=0); p.add_argument("--to", type=float, default=0)
p.add_argument("--fps", type=float, default=10)
a = p.parse_args()
FF = os.path.join(os.path.dirname(__file__), "..", "bin", "ffmpeg")
W, H = 320, 180
rng = ["-ss", str(a.ss)] + (["-to", str(a.to)] if a.to else [])
proc = subprocess.Popen([FF, "-v", "error", *rng, "-i", a.video, "-an", "-vf", f"fps={a.fps},scale={W}:{H}",
                         "-pix_fmt", "bgr24", "-f", "rawvideo", "-"], stdout=subprocess.PIPE, bufsize=W*H*3*32)
ys, xs = np.mgrid[0:H, 0:W].astype(np.float32)
# skip score bug band (top 14 px) and ticker (bottom 12 px)
band = (ys > 14) & (ys < H - 12)
res97, cam, green, n = [], [], [], 0
prev = None
while True:
    b = proc.stdout.read(W*H*3)
    if len(b) < W*H*3: break
    f = np.frombuffer(b, np.uint8).reshape(H, W, 3)
    g = cv2.cvtColor(f, cv2.COLOR_BGR2GRAY)
    hsv = cv2.cvtColor(f, cv2.COLOR_BGR2HSV)
    field = (hsv[..., 0] > 30) & (hsv[..., 0] < 90) & (hsv[..., 1] > 50)
    green.append(float(field[band].mean()))
    if prev is None:
        res97.append(0.0); cam.append(0.0)
    else:
        fl = cv2.calcOpticalFlowFarneback(prev, g, None, 0.5, 3, 15, 3, 5, 1.2, 0)
        m = band & field
        if m.sum() < 500: m = band
        X = np.stack([xs[m], ys[m], np.ones(m.sum(), np.float32)], 1)
        u, v = fl[..., 0][m], fl[..., 1][m]
        cu = np.linalg.lstsq(X, u, rcond=None)[0]; cv_ = np.linalg.lstsq(X, v, rcond=None)[0]
        # one robust refit dropping the moving players
        r = np.hypot(u - X @ cu, v - X @ cv_); keep = r < np.percentile(r, 80)
        cu = np.linalg.lstsq(X[keep], u[keep], rcond=None)[0]; cv_ = np.linalg.lstsq(X[keep], v[keep], rcond=None)[0]
        mb = band  # residual over the whole band (players stand on the field but their pixels are not green)
        Xa = np.stack([xs[mb], ys[mb], np.ones(mb.sum(), np.float32)], 1)
        r = np.hypot(fl[..., 0][mb] - Xa @ cu, fl[..., 1][mb] - Xa @ cv_)
        res97.append(float(np.percentile(r, 97)))
        cam.append(float(np.hypot(*(np.array([cu[2] + cu[0]*W/2 + cu[1]*H/2, cv_[2] + cv_[0]*W/2 + cv_[1]*H/2])))))
    prev = g; n += 1
    if n % 6000 == 0: print(f"flow {n/a.fps/60:.1f} min", flush=True)
np.savez_compressed(a.out, fps=a.fps, t0=a.ss, res=np.array(res97), cam=np.array(cam), green=np.array(green))
print("done", n)
