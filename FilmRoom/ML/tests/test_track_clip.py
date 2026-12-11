"""End to end on a synthetic clip: two 'players' cross the field, a fake
detector reports their boxes, and track_clip must keep each on one track
and save its torso crops."""
import csv

import cv2
import numpy as np

from filmroom_ml.track_clip import track_clip, write_labels


def make_clip(path, frames=60, fps=60):
    w, h = 640, 360
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, (w, h))
    truth = []
    for f in range(frames):
        img = np.full((h, w, 3), (40, 120, 40), np.uint8)  # grass
        a = (60 + f * 4, 100)
        b = (560 - f * 4, 200)
        for (x, y), color in ((a, (0, 0, 200)), (b, (230, 230, 230))):
            cv2.rectangle(img, (x, y), (x + 24, y + 56), color, -1)
        writer.write(img)
        truth.append([a, b])
    writer.release()
    return truth


class FakeDetector:
    """Finds the two colored blocks by color, like a perfect detector."""

    def __call__(self, rgb):
        boxes = []
        for lo, hi in (((150, 0, 0), (255, 80, 80)), ((200, 200, 200), (255, 255, 255))):
            mask = cv2.inRange(rgb, np.array(lo), np.array(hi))
            ys, xs = np.nonzero(mask)
            if len(xs):
                boxes.append([xs.min(), ys.min(), xs.max() + 1, ys.max() + 1])
        return np.array(boxes, float).reshape(-1, 4), np.full(len(boxes), 0.9)


def test_two_players_two_tracks_with_crops(tmp_path):
    clip = tmp_path / "rep01.mp4"
    make_clip(clip)
    rows = track_clip(str(clip), FakeDetector(), str(tmp_path / "crops"), fps=30, crop_every=3, min_height=20)
    assert len(rows) == 2, rows
    for r in rows:
        assert r["crops"] >= 5
        folder = tmp_path / "crops" / "rep01" / f"track_{r['track']:03d}"
        assert (folder / "sheet.jpg").exists()
    labels = write_labels(rows, str(tmp_path / "crops"))
    # Typing a number survives a second run.
    text = labels.read_text().splitlines()
    text[1] = text[1] + "23"
    labels.write_text("\n".join(text) + "\n")
    write_labels(rows, str(tmp_path / "crops"))
    with labels.open() as f:
        numbers = [r["number"] for r in csv.DictReader(f)]
    assert sorted(numbers) == ["", "23"]
