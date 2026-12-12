"""Reading frames from clips at a fixed analysis rate (like the app)."""
from __future__ import annotations

from collections.abc import Iterator

import cv2
import numpy as np


def frames(path: str, fps: float = 30.0, start: float = 0.0, end: float | None = None) -> Iterator[tuple[int, float, np.ndarray]]:
    """Yields (analysed frame index, seconds into clip, RGB frame).
    Analysed frame k is the first decoded frame at or after start + k / fps."""
    cap = cv2.VideoCapture(path)
    if not cap.isOpened():
        raise FileNotFoundError(path)
    src_fps = cap.get(cv2.CAP_PROP_FPS) or 60.0
    if start > 0:
        cap.set(cv2.CAP_PROP_POS_MSEC, start * 1000)
    n = 0
    last = -1
    interval = 1.0 / fps
    try:
        while True:
            ok, bgr = cap.read()
            if not ok:
                break
            pos = cap.get(cv2.CAP_PROP_POS_MSEC) / 1000
            t = pos if pos > 0 or n == 0 else start + n / src_fps
            n += 1
            if end is not None and t >= end:
                break
            k = int((t - start) / interval + 1e-3)
            if t < start - 1e-3 or k <= last:
                continue
            last = k
            yield k, t, cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
    finally:
        cap.release()
