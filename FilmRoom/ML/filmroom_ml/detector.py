"""Tiled RF-DETR detection on full video frames, the same way the app does
it: shrink the frame by ``frame_scale``, cut it into model-sized tiles, run
each, merge."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Protocol

import numpy as np
from PIL import Image

from .tiling import suppress, tiles

# RF-DETR's COCO-pretrained weights use COCO category ids, where 1 is person.
COCO_PERSON = 1


class Detector(Protocol):
    def __call__(self, frame_rgb: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        """Returns (boxes N x 4 as x1, y1, x2, y2 pixels; scores N)."""


@dataclass
class TiledRFDETR:
    """``weights``: a fine-tuned checkpoint (.pth), or None for the
    COCO-pretrained model (people only, used to pre-label the first frames).
    """

    weights: str | None = None
    variant: str = "nano"
    tile: tuple[int, int] | None = None  # (height, width); None = model resolution, square
    frame_scale: float = 0.6
    overlap: float = 0.15
    threshold: float = 0.3

    def __post_init__(self) -> None:
        import rfdetr

        cls = {"nano": rfdetr.RFDETRNano, "small": rfdetr.RFDETRSmall,
               "medium": rfdetr.RFDETRMedium}[self.variant]
        self.model = cls(pretrain_weights=self.weights) if self.weights else cls()
        res = self.model.model_config.resolution
        self.tile_hw = self.tile or (res, res)
        self.person_only = self.weights is None

    def __call__(self, frame_rgb: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        h, w = frame_rgb.shape[:2]
        s = self.frame_scale
        scaled = Image.fromarray(frame_rgb).resize((round(w * s), round(h * s)), Image.BILINEAR)
        th, tw = self.tile_hw
        all_boxes, all_scores = [], []
        for x, y, cw, ch in tiles(scaled.width, scaled.height, tw, th, self.overlap):
            crop = scaled.crop((round(x), round(y), round(x + cw), round(y + ch)))
            det = self.model.predict(crop, threshold=self.threshold, shape=(th, tw))
            keep = np.ones(len(det), dtype=bool)
            if self.person_only and det.class_id is not None:
                keep = det.class_id == COCO_PERSON
            if keep.any():
                b = det.xyxy[keep].astype(float)
                b[:, [0, 2]] += x
                b[:, [1, 3]] += y
                all_boxes.append(b / s)
                all_scores.append(det.confidence[keep].astype(float))
        if not all_boxes:
            return np.zeros((0, 4)), np.zeros(0)
        boxes, scores = np.concatenate(all_boxes), np.concatenate(all_scores)
        boxes[:, [0, 2]] = boxes[:, [0, 2]].clip(0, w)
        boxes[:, [1, 3]] = boxes[:, [1, 3]].clip(0, h)
        keep = suppress(boxes, scores)
        return boxes[keep], scores[keep]
