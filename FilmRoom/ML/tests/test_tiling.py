import numpy as np

from filmroom_ml.tiling import suppress, tiles


def test_tiles_cover_frame_edge_to_edge():
    t = tiles(1152, 648, 672, 384, 0.15)
    assert len(t) == 4
    assert max(x + w for x, _, w, _ in t) == 1152
    assert max(y + h for _, y, _, h in t) == 648
    assert min(x for x, *_ in t) == 0


def test_small_frame_is_one_tile():
    assert len(tiles(300, 200, 384, 384)) == 1


def test_suppress_merges_tile_duplicates():
    # Same cases as TilingTests.testSuppressMergesTileDuplicates in Swift.
    boxes = np.array([[102, 101, 132, 161],   # b 0.8
                      [100, 100, 115, 160],   # half 0.7
                      [100, 100, 130, 160],   # a 0.9
                      [300, 100, 330, 160]],  # other 0.6
                     dtype=float)
    scores = np.array([0.8, 0.7, 0.9, 0.6])
    assert suppress(boxes, scores).tolist() == [2, 3]
