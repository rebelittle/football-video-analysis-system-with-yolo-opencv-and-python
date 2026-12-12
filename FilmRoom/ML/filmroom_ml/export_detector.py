"""Export a trained RF-DETR checkpoint as the app's PlayerDetector.mlpackage.

    python -m filmroom_ml.export_detector runs/detector/checkpoint_best_total.pth \\
        --variant nano --tile 384 672 --frame-scale 0.6 --out ../App/Models

Uses rfdetr's own Core ML exporter (rfdetr >= 1.9), then adds the
metadata the app reads:

- ``filmroom.player_classes``: which logit columns mean "player"
  (default: every class, right for a one-class model).
- ``filmroom.frame_scale``: how much the app shrinks a frame before
  cutting tiles. With a 384x672 tile and 0.6, a 1080p frame is 4 tiles.
  The app's camera-view modes override it (All-22 0.8 = 9 tiles,
  sideline 0.6 = 4 tiles; see TrackingProfile.swift), so this is only the
  fallback for a mode that doesn't set one.

The tile must be divisible by 32 (patch size 16 x 2 windows for
Nano/Small). The app finds the input size and the box/logit outputs from
the model itself, so other sizes work without app changes.
"""
from __future__ import annotations

import argparse
import shutil
from pathlib import Path


def export(weights: str | None, variant: str, tile: tuple[int, int], frame_scale: float, out_dir: str,
           player_classes: list[int] | None = None, fp16: bool = True, num_classes: int | None = None,
           random_init: bool = False) -> Path:
    """``weights`` None = RF-DETR's COCO-pretrained weights (downloaded).
    ``random_init`` skips all weights; only for testing the export path."""
    import coremltools as ct
    import rfdetr

    cls = {"nano": rfdetr.RFDETRNano, "small": rfdetr.RFDETRSmall, "medium": rfdetr.RFDETRMedium}[variant]
    kwargs = {}
    if num_classes is not None:
        kwargs["num_classes"] = num_classes
    if weights or random_init:
        model = cls(pretrain_weights=weights, **kwargs)
    else:
        model = cls(**kwargs)
    h, w = tile
    if h % 32 or w % 32:
        raise SystemExit(f"tile {h}x{w} must be divisible by 32")
    tmp = Path(out_dir) / ".export_tmp"
    raw = Path(model.export(format="coreml", output_dir=str(tmp), shape=(h, w),
                            coreml_precision="float16" if fp16 else None))
    ml = ct.models.MLModel(str(raw), skip_model_load=True)
    meta = ml.user_defined_metadata
    meta["filmroom.frame_scale"] = f"{frame_scale:g}"
    if player_classes:
        meta["filmroom.player_classes"] = ",".join(str(c) for c in player_classes)
    ml.short_description = f"Film Room player detector (RF-DETR {variant}, {h}x{w} tiles)"
    ml.license = "Apache-2.0 (RF-DETR); weights fine-tuned on our own footage"
    dest = Path(out_dir) / "PlayerDetector.mlpackage"
    if dest.exists():
        shutil.rmtree(dest)
    ml.save(str(dest))
    shutil.rmtree(tmp, ignore_errors=True)
    return dest


def main(argv: list[str] | None = None) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("weights", nargs="?", help="checkpoint .pth (omit for COCO-pretrained, people = class 1)")
    p.add_argument("--variant", choices=["nano", "small", "medium"], default="nano")
    p.add_argument("--tile", type=int, nargs=2, metavar=("H", "W"), default=(384, 672))
    p.add_argument("--frame-scale", type=float, default=0.6)
    p.add_argument("--player-classes", type=int, nargs="*")
    p.add_argument("--fp32", action="store_true", help="full precision (bigger, slower on the Neural Engine)")
    p.add_argument("--out", default="../App/Models")
    a = p.parse_args(argv)
    classes = a.player_classes
    if not a.weights and not classes:
        classes = [1]  # COCO person
    dest = export(a.weights, a.variant, tuple(a.tile), a.frame_scale, a.out, classes, fp16=not a.fp32)
    print(f"Wrote {dest}. Regenerate the Xcode project (xcodegen generate) so it is bundled.")


if __name__ == "__main__":
    main()
