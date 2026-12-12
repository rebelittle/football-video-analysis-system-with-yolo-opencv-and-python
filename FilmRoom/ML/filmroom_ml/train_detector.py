"""Fine-tune RF-DETR to find players in our drone all-22 frames.

Dataset: the COCO layout RF-DETR reads (what ``prelabel`` writes and
Roboflow, CVAT and Label Studio can export):

    dataset/train/_annotations.coco.json + images
    dataset/valid/_annotations.coco.json + images
    dataset/test/_annotations.coco.json + images   (optional)

One class, "player" (officials either left out or labeled as their own
class and left out of ``filmroom.player_classes`` at export).

    python -m filmroom_ml.train_detector dataset --variant nano --epochs 50

Training wants an NVIDIA GPU (a rented cloud GPU is fine); on a Mac it
runs on CPU/MPS and is slow. Only Nano, Small, Medium and Large are
Apache-2.0; the smaller and XL sizes need a paid Roboflow plan.
"""
from __future__ import annotations

import argparse


def main(argv: list[str] | None = None) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("dataset_dir")
    p.add_argument("--variant", choices=["nano", "small", "medium"], default="nano")
    p.add_argument("--epochs", type=int, default=50)
    p.add_argument("--batch-size", type=int, default=4)
    p.add_argument("--grad-accum", type=int, default=4, help="batch_size x grad_accum ~ 16 is RF-DETR's usual")
    p.add_argument("--lr", type=float, default=1e-4)
    p.add_argument("--output-dir", default="runs/detector")
    a = p.parse_args(argv)

    import rfdetr

    cls = {"nano": rfdetr.RFDETRNano, "small": rfdetr.RFDETRSmall, "medium": rfdetr.RFDETRMedium}[a.variant]
    model = cls()  # starts from the COCO-pretrained weights
    model.train(dataset_dir=a.dataset_dir, epochs=a.epochs, batch_size=a.batch_size,
                grad_accum_steps=a.grad_accum, lr=a.lr, output_dir=a.output_dir)
    print(f"Done. Export with: python -m filmroom_ml.export_detector {a.output_dir}/checkpoint_best_total.pth --variant {a.variant}")


if __name__ == "__main__":
    main()
