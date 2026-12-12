"""Runs the tiled RF-DETR wrapper on a 1080p frame with an untrained
one-class model (no weight download), to check the rfdetr predict() call,
tile mapping and clipping work end to end."""
import numpy as np
import pytest

from filmroom_ml.detector import TiledRFDETR


@pytest.mark.slow
def test_tiled_predict_runs_and_boxes_stay_in_frame():
    import rfdetr

    det = object.__new__(TiledRFDETR)
    det.weights, det.variant, det.tile, det.frame_scale, det.overlap, det.threshold = None, "nano", (384, 672), 0.6, 0.15, 0.0
    det.model = rfdetr.RFDETRNano(pretrain_weights=None, num_classes=1)
    det.tile_hw = (384, 672)
    det.person_only = False
    frame = np.random.default_rng(0).integers(0, 255, (1080, 1920, 3), dtype=np.uint8)
    boxes, scores = det(frame)
    assert boxes.shape[1] == 4 and len(boxes) == len(scores) > 0
    assert boxes[:, [0, 2]].min() >= 0 and boxes[:, [0, 2]].max() <= 1920
    assert boxes[:, [1, 3]].min() >= 0 and boxes[:, [1, 3]].max() <= 1080
