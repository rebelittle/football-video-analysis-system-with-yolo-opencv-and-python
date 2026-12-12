"""Trains the jersey classifier for one epoch on drawn digits and exports
it, checking the Core ML model has what the app's CoreMLJerseyReader
expects: an RGB image input and class labels "0".."99" plus "none"."""
import csv

import coremltools as ct
from PIL import Image, ImageDraw

from filmroom_ml import jersey


def make_crops(root, tracks=6, per_track=8):
    rows = []
    for t in range(tracks):
        number = [7, 23, 55][t % 3]
        d = root / "clipA" / f"track_{t:03d}"
        d.mkdir(parents=True)
        for i in range(per_track):
            im = Image.new("RGB", (40, 64), (180, 20, 20) if t % 2 else (235, 235, 235))
            ImageDraw.Draw(im).text((8 + i % 3, 20), str(number), fill=(0, 0, 0))
            im.save(d / f"{i:05d}.jpg")
        rows.append({"clip": "clipA", "track": t, "crops": per_track, "frames": per_track, "number": number})
    rows.append({"clip": "clipA", "track": 99, "crops": 0, "frames": 0, "number": "skip"})
    with (root / "labels.csv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["clip", "track", "crops", "frames", "number"])
        w.writeheader()
        w.writerows(rows)


def test_labels_split_by_track(tmp_path):
    make_crops(tmp_path)
    groups = jersey.load_labels(str(tmp_path))
    assert len(groups) == 6
    train, valid = jersey.split_tracks(groups)
    train_dirs = {p.parent for p, _ in train}
    valid_dirs = {p.parent for p, _ in valid}
    assert train_dirs and valid_dirs and not (train_dirs & valid_dirs)


def test_train_and_export(tmp_path):
    make_crops(tmp_path)
    weights = jersey.train(str(tmp_path), out=str(tmp_path / "run"), epochs=1, batch_size=16)
    dest = jersey.export(str(weights), out=str(tmp_path / "models"))
    spec = ct.utils.load_spec(str(dest))
    inp = spec.description.input[0]
    assert inp.type.WhichOneof("Type") == "imageType"
    assert (inp.type.imageType.width, inp.type.imageType.height) == (96, 96)
    assert spec.description.predictedFeatureName == "classLabel"
    assert jersey.CLASSES == [str(i) for i in range(100)] + ["none"]
    assert set(jersey.CLASSES) <= set(class_labels(spec))


def class_labels(spec):
    """An ML Program classifier keeps its labels as a string constant
    feeding the classify op, so collect the string values in the program."""
    import re

    return re.findall(r'values: "([^"]*)"', str(spec.mlProgram))
