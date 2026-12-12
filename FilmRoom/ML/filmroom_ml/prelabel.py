"""Pull frames from drone clips and pre-draw player boxes, so labeling the
detector's training set is fixing boxes rather than drawing all 22.

    python -m filmroom_ml.prelabel clips/*.MP4 --every 1.0 --out dataset

Writes the COCO layout RF-DETR trains on (dataset/train, dataset/valid,
each with _annotations.coco.json). Import it into a labeling tool that
reads COCO (CVAT, Label Studio and Roboflow all do), fix boxes, delete
officials and sideline people, then export COCO again and train.

The first pass uses RF-DETR's COCO-pretrained "person" class; after the
first model is trained, pass ``--weights`` to pre-label with it instead.
Frames from one clip all go to the same split, so validation is honest.
"""
from __future__ import annotations

import argparse
import json
import random
from pathlib import Path

from PIL import Image

from . import modes
from .detector import Detector, TiledRFDETR
from .video import frames

CATEGORY = {"id": 1, "name": "player", "supercategory": "none"}


def prelabel(clips: list[str], detector: Detector, out: str, every: float = 1.0, valid_share: float = 0.15,
             seed: int = 0) -> dict[str, int]:
    rng = random.Random(seed)
    out_dir = Path(out)
    splits: dict[str, dict] = {}
    counts = {"train": 0, "valid": 0}
    for clip in clips:
        split = "valid" if rng.random() < valid_share else "train"
        coco = splits.setdefault(split, {"images": [], "annotations": [], "categories": [CATEGORY]})
        (out_dir / split).mkdir(parents=True, exist_ok=True)
        for _, t, rgb in frames(clip, fps=1.0 / every):
            image_id = len(coco["images"]) + 1
            name = f"{Path(clip).stem}_{t:08.3f}.jpg"
            Image.fromarray(rgb).save(out_dir / split / name, quality=92)
            h, w = rgb.shape[:2]
            coco["images"].append({"id": image_id, "file_name": name, "width": w, "height": h})
            boxes, _ = detector(rgb)
            for x1, y1, x2, y2 in boxes.tolist():
                coco["annotations"].append({
                    "id": len(coco["annotations"]) + 1, "image_id": image_id, "category_id": CATEGORY["id"],
                    "bbox": [x1, y1, x2 - x1, y2 - y1], "area": (x2 - x1) * (y2 - y1), "iscrowd": 0,
                })
            counts[split] += 1
    for split, coco in splits.items():
        (out_dir / split / "_annotations.coco.json").write_text(json.dumps(coco))
    return counts


def main(argv: list[str] | None = None) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("clips", nargs="+")
    p.add_argument("--every", type=float, default=1.0, help="seconds between saved frames")
    p.add_argument("--out", default="dataset")
    p.add_argument("--weights", help="our trained checkpoint; default COCO-pretrained people")
    p.add_argument("--variant", default="nano")
    p.add_argument("--mode", choices=modes.MODES, default="all22",
                   help="camera view, sets frame scale and tile overlap like the app")
    a = p.parse_args(argv)
    m = modes.get(a.mode)
    detector = TiledRFDETR(weights=a.weights, variant=a.variant, frame_scale=m.frame_scale, overlap=m.overlap)
    counts = prelabel(a.clips, detector, a.out, a.every)
    print(f"Saved {counts['train']} train and {counts['valid']} valid frames to {a.out}")


if __name__ == "__main__":
    main()
