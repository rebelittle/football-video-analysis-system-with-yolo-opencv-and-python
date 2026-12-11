"""Exports an untrained one-class RF-DETR Nano at the 16:9 tile size and
checks the parts the app relies on (RFDETRDetector in
App/Tracking/PlayerDetectors.swift): a 1x3xHxW float input, a [1, Q, 4]
boxes output, a [1, Q, C] logits output, and the frame-scale metadata."""
import coremltools as ct
import pytest

from filmroom_ml.export_detector import export


@pytest.mark.slow
def test_export_shapes_and_metadata(tmp_path):
    dest = export(None, "nano", (384, 672), 0.6, str(tmp_path), player_classes=[0, 1], num_classes=1,
                  random_init=True)
    spec = ct.utils.load_spec(str(dest))
    (inp,) = spec.description.input
    assert list(inp.type.multiArrayType.shape) == [1, 3, 384, 672]
    shapes = sorted(list(o.type.multiArrayType.shape) for o in spec.description.output)
    assert [1, 300, 4] in shapes
    assert any(s[:2] == [1, 300] and s[2] != 4 for s in shapes)
    meta = dict(spec.description.metadata.userDefined)
    assert meta["filmroom.frame_scale"] == "0.6"
    assert meta["filmroom.player_classes"] == "0,1"
