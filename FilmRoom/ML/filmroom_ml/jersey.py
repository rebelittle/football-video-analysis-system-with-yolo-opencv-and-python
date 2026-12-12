"""Jersey number classifier: 101 classes ("0" to "99", plus "none" for a
crop where no number shows), trained on the torso crops from
``track_clip`` and exported as the app's JerseyNumber.mlpackage.

    python -m filmroom_ml.jersey train crops --epochs 30
    python -m filmroom_ml.jersey export runs/jersey/best.pt --out ../App/Models

Model: torchvision MobileNetV3-Small (BSD-3-Clause), small enough to run
on every tracked player many times per play. Train/validation are split
by track, never by crop, so the score isn't inflated by near-identical
frames of the same player.

Reading numbers from above is hard and this is the part most likely to
need many labeled plays. Until it is good, the app falls back to Apple's
text recognizer and the coach fixes numbers in the review sheet.
"""
from __future__ import annotations

import argparse
import csv
import random
from pathlib import Path

import numpy as np
from PIL import Image

CLASSES = [str(i) for i in range(100)] + ["none"]
SIZE = 96
MEAN = (0.485, 0.456, 0.406)
STD = (0.229, 0.224, 0.225)


def load_labels(crops_dir: str) -> list[tuple[list[Path], int]]:
    """[(crop paths of one track, class index)] for every labeled track."""
    root = Path(crops_dir)
    groups = []
    with (root / "labels.csv").open() as f:
        for r in csv.DictReader(f):
            label = (r.get("number") or "").strip().lower()
            if label in ("", "skip"):
                continue
            if label == "none":
                cls = CLASSES.index("none")
            elif label.isdigit() and 0 <= int(label) <= 99:
                cls = int(label)
            else:
                raise ValueError(f"labels.csv: bad number {label!r} for {r['clip']} track {r['track']}")
            paths = sorted(p for p in (root / r["clip"] / f"track_{int(r['track']):03d}").glob("*.jpg") if p.name != "sheet.jpg")
            if paths:
                groups.append((paths, cls))
    return groups


def split_tracks(groups, valid_share: float = 0.2, seed: int = 0):
    rng = random.Random(seed)
    order = list(range(len(groups)))
    rng.shuffle(order)
    n_valid = max(1, int(len(groups) * valid_share)) if len(groups) > 1 else 0
    valid = [groups[i] for i in order[:n_valid]]
    train = [groups[i] for i in order[n_valid:]]
    flat = lambda gs: [(p, c) for paths, c in gs for p in paths]  # noqa: E731
    return flat(train), flat(valid)


def build_model(pretrained: bool = False):
    import torch.nn as nn
    from torchvision.models import MobileNet_V3_Small_Weights, mobilenet_v3_small

    model = mobilenet_v3_small(weights=MobileNet_V3_Small_Weights.DEFAULT if pretrained else None)
    model.classifier[-1] = nn.Linear(model.classifier[-1].in_features, len(CLASSES))
    return model


class _Crops:
    def __init__(self, items, train: bool):
        from torchvision import transforms as T

        self.items = items
        aug = [T.RandomResizedCrop(SIZE, scale=(0.7, 1.0), ratio=(0.6, 1.4)),
               T.ColorJitter(0.4, 0.4, 0.3, 0.05), T.RandomRotation(10)] if train else [T.Resize((SIZE, SIZE))]
        # No horizontal flip: it turns 23 into a mirrored, different-looking number.
        self.tf = T.Compose(aug + [T.ToTensor(), T.Normalize(MEAN, STD)])

    def __len__(self):
        return len(self.items)

    def __getitem__(self, i):
        path, cls = self.items[i]
        return self.tf(Image.open(path).convert("RGB")), cls


def train(crops_dir: str, out: str = "runs/jersey", epochs: int = 30, batch_size: int = 64, lr: float = 1e-3,
          pretrained: bool = False, seed: int = 0) -> Path:
    import torch
    from torch.utils.data import DataLoader

    torch.manual_seed(seed)
    groups = load_labels(crops_dir)
    if not groups:
        raise SystemExit("No labeled tracks in labels.csv yet.")
    train_items, valid_items = split_tracks(groups, seed=seed)
    device = "cuda" if torch.cuda.is_available() else ("mps" if torch.backends.mps.is_available() else "cpu")
    model = build_model(pretrained).to(device)
    opt = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, T_max=epochs)
    dl = DataLoader(_Crops(train_items, True), batch_size=batch_size, shuffle=True, num_workers=0)
    vdl = DataLoader(_Crops(valid_items, False), batch_size=batch_size, num_workers=0)
    loss_fn = torch.nn.CrossEntropyLoss(label_smoothing=0.05)
    out_dir = Path(out)
    out_dir.mkdir(parents=True, exist_ok=True)
    best = -1.0
    for epoch in range(epochs):
        model.train()
        for x, y in dl:
            opt.zero_grad()
            loss = loss_fn(model(x.to(device)), y.to(device))
            loss.backward()
            opt.step()
        sched.step()
        acc = evaluate(model, vdl, device) if valid_items else 0.0
        print(f"epoch {epoch + 1}/{epochs} loss {loss.item():.3f} valid acc {acc:.3f}")
        if acc >= best:
            best = acc
            torch.save(model.state_dict(), out_dir / "best.pt")
    return out_dir / "best.pt"


def evaluate(model, loader, device) -> float:
    import torch

    model.eval()
    right = total = 0
    with torch.no_grad():
        for x, y in loader:
            right += (model(x.to(device)).argmax(1).cpu() == y).sum().item()
            total += len(y)
    return right / max(total, 1)


def export(weights: str, out: str = "../App/Models") -> Path:
    """Core ML classifier taking an RGB image. ImageNet normalisation is
    built into the model, so Vision can feed it camera frames directly."""
    import coremltools as ct
    import torch

    class WithNorm(torch.nn.Module):
        def __init__(self, net):
            super().__init__()
            self.net = net
            self.register_buffer("mean", torch.tensor(MEAN).view(1, 3, 1, 1))
            self.register_buffer("std", torch.tensor(STD).view(1, 3, 1, 1))

        def forward(self, x):  # x is RGB in 0..1
            return torch.softmax(self.net((x - self.mean) / self.std), dim=1)

    net = build_model(False)
    net.load_state_dict(torch.load(weights, map_location="cpu"))
    model = WithNorm(net).eval()
    traced = torch.jit.trace(model, torch.rand(1, 3, SIZE, SIZE))
    ml = ct.convert(traced, convert_to="mlprogram",
                    inputs=[ct.ImageType(name="image", shape=(1, 3, SIZE, SIZE), scale=1 / 255.0,
                                         color_layout=ct.colorlayout.RGB)],
                    classifier_config=ct.ClassifierConfig(CLASSES),
                    minimum_deployment_target=ct.target.iOS16)
    ml.short_description = "Film Room jersey number classifier (0-99, none)"
    dest = Path(out) / "JerseyNumber.mlpackage"
    dest.parent.mkdir(parents=True, exist_ok=True)
    ml.save(str(dest))
    return dest


def main(argv: list[str] | None = None) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    t = sub.add_parser("train")
    t.add_argument("crops_dir")
    t.add_argument("--epochs", type=int, default=30)
    t.add_argument("--out", default="runs/jersey")
    t.add_argument("--pretrained", action="store_true", help="start from ImageNet weights (downloads them)")
    e = sub.add_parser("export")
    e.add_argument("weights")
    e.add_argument("--out", default="../App/Models")
    a = p.parse_args(argv)
    if a.cmd == "train":
        print(f"Best weights: {train(a.crops_dir, a.out, a.epochs, pretrained=a.pretrained)}")
    else:
        print(f"Wrote {export(a.weights, a.out)}")


if __name__ == "__main__":
    main()
