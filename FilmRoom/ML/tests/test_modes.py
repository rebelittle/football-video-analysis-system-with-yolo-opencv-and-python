"""Camera-view modes: same numbers as the app, trackers build, and the
sideline mode follows a panning camera on a synthetic clip."""
import re
from pathlib import Path

import cv2
import numpy as np
import pytest

from filmroom_ml import modes
from filmroom_ml.track_clip import track_clip

SWIFT = Path(__file__).resolve().parents[2] / "Sources/FilmRoomKit/Tracking/TrackingProfile.swift"


def swift_preset(name: str) -> str:
    text = SWIFT.read_text()
    start = text.index(f"public static let {name}: TrackingProfile")
    return text[start:text.index("}()", start)]


@pytest.mark.parametrize("mode,swift_name", [(modes.ALL22, "allTwentyTwo"), (modes.SIDELINE, "sideline")])
def test_python_modes_match_the_app(mode, swift_name):
    block = swift_preset(swift_name)

    def num(pattern):
        return float(re.search(pattern, block).group(1))

    assert num(r"t\.firstBuffer = ([\d.]+)") == mode.buffer_first
    assert num(r"t\.secondBuffer = ([\d.]+)") == mode.buffer_second
    assert num(r"t\.lostTrackSeconds = ([\d.]+)") == mode.lost_seconds
    assert num(r"frameScale: ([\d.]+)") == mode.frame_scale
    assert num(r"tileOverlap: ([\d.]+)") == mode.overlap
    assert re.search(r"compensateCameraMotion: (true|false)", block).group(1) == str(mode.camera_motion).lower()


def test_trackers_build():
    from trackers import BoTSORTTracker, CBIoUTracker

    assert isinstance(modes.make_tracker(modes.ALL22), CBIoUTracker)
    assert isinstance(modes.make_tracker(modes.SIDELINE), BoTSORTTracker)
    with pytest.raises(ValueError):
        modes.get("endzone")


def make_panning_clip(path, frames=90, fps=60, pan=3):
    """Two players stand still on a textured field while the camera pans
    left ``pan`` px a frame, so field and players slide right on screen."""
    w, h = 640, 360
    rng = np.random.default_rng(0)
    field = cv2.GaussianBlur(rng.integers(0, 255, (h, w + frames * pan, 3), dtype=np.uint8), (0, 0), 2)
    field = (field * 0.4 + np.array([30, 90, 30])).astype(np.uint8)
    players = [((110, 100), (0, 0, 200)), ((270, 200), (230, 230, 230))]   # BGR
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, (w, h))
    for f in range(frames):
        x0 = (frames - 1 - f) * pan
        img = np.ascontiguousarray(field[:, x0:x0 + w])
        for (px, py), color in players:
            sx = px + f * pan
            cv2.rectangle(img, (sx, py), (sx + 24, py + 56), color, -1)
        writer.write(img)
    writer.release()


class ColorDetector:
    def __call__(self, rgb):
        boxes = []
        for lo, hi in (((150, 0, 0), (255, 60, 60)), ((215, 215, 215), (255, 255, 255))):
            mask = cv2.inRange(rgb, np.array(lo), np.array(hi))
            ys, xs = np.nonzero(mask)
            if len(xs):
                boxes.append([xs.min(), ys.min(), xs.max() + 1, ys.max() + 1])
        return np.array(boxes, float).reshape(-1, 4), np.full(len(boxes), 0.9)


def test_sideline_mode_runs_on_a_panning_clip(tmp_path):
    clip = tmp_path / "pan.mp4"
    make_panning_clip(clip)
    rows = track_clip(str(clip), ColorDetector(), str(tmp_path / "crops"), fps=30, crop_every=3,
                      min_height=20, mode="sideline")
    assert len(rows) == 2, rows
