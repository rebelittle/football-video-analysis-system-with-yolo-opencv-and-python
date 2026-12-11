"""Tile layout and box merging, kept identical to the app's Swift version
(FilmRoom/Sources/FilmRoomKit/Tracking/Tiling.swift) so offline results
match what the iPad sees. Boxes are (x1, y1, x2, y2) in pixels."""
from __future__ import annotations

import math

import numpy as np


def tiles(width: float, height: float, tile_w: float, tile_h: float, overlap: float = 0.15) -> list[tuple[float, float, float, float]]:
    """Evenly spread tiles covering the image edge to edge, overlapping by
    at least ``overlap`` of a tile. Returns (x, y, w, h) tuples."""

    def starts(length: float, tile: float) -> list[float]:
        if length <= tile or tile <= 0:
            return [0.0]
        step = tile * (1 - min(max(overlap, 0.0), 0.9))
        count = math.ceil((length - tile) / step) + 1
        spacing = (length - tile) / (count - 1)
        return [i * spacing for i in range(count)]

    return [(x, y, min(tile_w, width), min(tile_h, height))
            for y in starts(height, tile_h) for x in starts(width, tile_w)]


def _area(b: np.ndarray) -> float:
    return max(b[2] - b[0], 0.0) * max(b[3] - b[1], 0.0)


def _intersection(a: np.ndarray, b: np.ndarray) -> float:
    w = min(a[2], b[2]) - max(a[0], b[0])
    h = min(a[3], b[3]) - max(a[1], b[1])
    return w * h if w > 0 and h > 0 else 0.0


def suppress(boxes: np.ndarray, scores: np.ndarray, iou_threshold: float = 0.5, containment: float = 0.8) -> np.ndarray:
    """Greedy NMS that also drops a box mostly inside a higher-scoring one
    (half-player boxes where a tile edge cuts someone). Returns kept indices
    in score order."""
    order = np.argsort(-scores, kind="stable")
    kept: list[int] = []
    for i in order:
        b = boxes[i]
        clash = False
        for k in kept:
            inter = _intersection(boxes[k], b)
            union = _area(boxes[k]) + _area(b) - inter
            if union > 0 and inter / union > iou_threshold:
                clash = True
                break
            if _area(b) > 0 and inter / _area(b) > containment:
                clash = True
                break
        if not clash:
            kept.append(int(i))
    return np.array(kept, dtype=int)
