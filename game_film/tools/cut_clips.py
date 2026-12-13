"""Cut plays listed in plays.csv (columns: n, start, end, name) from the game video.
Frame-accurate: re-encodes with the Mac's hardware H.264 encoder at a bitrate above
the source's (3.6 Mb/s), so there is no visible quality loss. Stream copy would snap
the start to the previous keyframe (up to ~2 s early), which breaks the
"1 s before the snap" rule.
python cut_clips.py VIDEO plays.csv OUTDIR [--only N]"""
import csv, os, subprocess, sys, argparse

p = argparse.ArgumentParser(); p.add_argument("video"); p.add_argument("plays"); p.add_argument("outdir")
p.add_argument("--only", type=int); p.add_argument("--force", action="store_true")
a = p.parse_args()
FF = os.path.join(os.path.dirname(__file__), "..", "bin", "ffmpeg")
os.makedirs(a.outdir, exist_ok=True)
for r in csv.DictReader(open(a.plays)):
    if a.only and int(r["n"]) != a.only:
        continue
    out = os.path.join(a.outdir, r["name"] + ".mp4")
    if os.path.exists(out) and not a.force:
        continue
    s, e = float(r["start"]), float(r["end"])
    cmd = [FF, "-v", "error", "-y", "-ss", f"{max(0, s - 3):.3f}", "-i", a.video, "-ss", f"{min(3, s):.3f}",
           "-t", f"{e - s:.3f}", "-c:v", "h264_videotoolbox", "-b:v", "8M", "-profile:v", "high",
           "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", out]
    subprocess.run(cmd, check=True)
    print("cut", out, flush=True)
