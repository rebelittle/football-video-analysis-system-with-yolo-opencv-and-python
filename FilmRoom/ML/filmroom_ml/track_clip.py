"""Track players through clips and save each player's torso crops, to
build the jersey-number dataset fast: a track is one player for the whole
play, so typing one number labels every crop of that track.

    python -m filmroom_ml.track_clip clips/*.MP4 --weights runs/detector/checkpoint_best_total.pth --out crops

Writes, per clip and track, ``crops/<clip>/track_<id>/<frame>.jpg`` plus a
``sheet.jpg`` contact sheet, and ``crops/labels.csv`` with an empty
``number`` column. Fill it in with the jersey number, ``none`` (number
never visible) or ``skip`` (official, sideline, mixed-up track). Then run
``python -m filmroom_ml.jersey train crops``.

Crops use the same torso box as the app (PlayerCropper.torso in
App/Tracking/JerseyReaders.swift). Tracking uses the ``trackers``
package (Apache-2.0), set up by ``--mode`` the same way as the app's
camera views: ``all22`` (drone behind the QB, the default) or ``sideline``
(high sideline view, follows the camera's pan and zoom). See modes.py.
"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

import numpy as np
from PIL import Image

from . import modes
from .detector import Detector, TiledRFDETR
from .video import frames

# Same as the app: x 10%..90% of the box width, y 8%..58% of its height.
TORSO = (0.10, 0.08, 0.90, 0.58)


def torso(box: np.ndarray) -> tuple[float, float, float, float]:
    x1, y1, x2, y2 = box
    w, h = x2 - x1, y2 - y1
    return (x1 + w * TORSO[0], y1 + h * TORSO[1], x1 + w * TORSO[2], y1 + h * TORSO[3])


def contact_sheet(paths: list[Path], dest: Path, cell: int = 96, columns: int = 8) -> None:
    picks = paths[:: max(1, len(paths) // columns)][:columns]
    sheet = Image.new("RGB", (cell * len(picks), cell), "black")
    for i, p in enumerate(picks):
        im = Image.open(p).convert("RGB")
        im.thumbnail((cell, cell))
        sheet.paste(im, (i * cell + (cell - im.width) // 2, (cell - im.height) // 2))
    sheet.save(dest, quality=90)


def track_clip(clip: str, detector: Detector, out: str, fps: float = 30.0, crop_every: int = 3,
               min_height: float = 40.0, make_tracker=None, mode: str = "all22") -> list[dict]:
    """Returns one row per track: clip, track, crops, frames."""
    import supervision as sv

    m = modes.get(mode)
    # Only the mode's own tracker is known to take the frame (for camera
    # motion); a tracker passed in gets detections only.
    pass_frame = make_tracker is None and modes.wants_frame(m)
    if make_tracker is None:
        def make_tracker():
            return modes.make_tracker(m, fps)

    tracker = make_tracker()
    clip_dir = Path(out) / Path(clip).stem
    saved: dict[int, list[Path]] = {}
    seen: dict[int, int] = {}
    for k, _, rgb in frames(clip, fps=fps):
        boxes, scores = detector(rgb)
        dets = sv.Detections(xyxy=boxes.astype(np.float32).reshape(-1, 4), confidence=scores.astype(np.float32))
        if pass_frame:
            tracked = tracker.update(dets, frame=np.ascontiguousarray(rgb[:, :, ::-1]))
        else:
            tracked = tracker.update(dets)
        if tracked.tracker_id is None:
            continue
        image = None
        for box, tid in zip(tracked.xyxy, tracked.tracker_id):
            tid = int(tid)
            if tid < 0:
                continue  # not confirmed yet
            seen[tid] = seen.get(tid, 0) + 1
            if (k + tid) % crop_every or box[3] - box[1] < min_height:
                continue
            image = image or Image.fromarray(rgb)
            d = clip_dir / f"track_{tid:03d}"
            d.mkdir(parents=True, exist_ok=True)
            path = d / f"{k:05d}.jpg"
            image.crop(tuple(round(v) for v in torso(box))).save(path, quality=92)
            saved.setdefault(tid, []).append(path)
    rows = []
    for tid, paths in sorted(saved.items()):
        contact_sheet(paths, paths[0].parent / "sheet.jpg")
        rows.append({"clip": Path(clip).stem, "track": tid, "crops": len(paths), "frames": seen.get(tid, 0)})
    return rows


def write_labels(rows: list[dict], out: str) -> Path:
    """Adds rows to labels.csv, keeping numbers already typed in."""
    path = Path(out) / "labels.csv"
    existing: dict[tuple[str, int], str] = {}
    if path.exists():
        with path.open() as f:
            for r in csv.DictReader(f):
                existing[(r["clip"], int(r["track"]))] = r.get("number", "")
    merged = {(r["clip"], r["track"]): {**r, "number": existing.get((r["clip"], r["track"]), "")} for r in rows}
    for key, number in existing.items():
        merged.setdefault(key, {"clip": key[0], "track": key[1], "crops": "", "frames": "", "number": number})
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["clip", "track", "crops", "frames", "number"])
        w.writeheader()
        for key in sorted(merged):
            w.writerow(merged[key])
    return path


def main(argv: list[str] | None = None) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("clips", nargs="+")
    p.add_argument("--weights", help="our trained detector; default COCO-pretrained people")
    p.add_argument("--variant", default="nano")
    p.add_argument("--fps", type=float, default=30.0)
    p.add_argument("--mode", choices=modes.MODES, default="all22",
                   help="camera view: all22 (drone behind the QB) or sideline (high sideline view)")
    p.add_argument("--out", default="crops")
    a = p.parse_args(argv)
    m = modes.get(a.mode)
    detector = TiledRFDETR(weights=a.weights, variant=a.variant, frame_scale=m.frame_scale, overlap=m.overlap)
    rows = []
    for clip in a.clips:
        rows += track_clip(clip, detector, a.out, fps=a.fps, mode=a.mode)
        print(f"{clip}: {sum(1 for r in rows if r['clip'] == Path(clip).stem)} tracks")
    print(f"Fill in the number column of {write_labels(rows, a.out)}")


if __name__ == "__main__":
    main()
