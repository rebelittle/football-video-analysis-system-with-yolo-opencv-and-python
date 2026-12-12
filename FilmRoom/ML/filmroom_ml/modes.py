"""Camera-view tracking modes, matching the app's TrackingProfile
(FilmRoom/Sources/FilmRoomKit/Tracking/TrackingProfile.swift) so crops and
offline results come out the way the iPad sees them.

- ``all22``: drone behind the quarterback, whole field in view (1080p60).
  Small players, camera mostly still. C-BIoU cascaded matching.
- ``sideline``: high vantage point on the sideline. Bigger players that
  cross in depth, camera pans and zooms. BoT-SORT with camera motion
  compensation and a tighter buffered IoU.

No real footage has been run through these yet: see ML/README.md,
"Tracking modes", for which values come from a source and which are
reasoned defaults to tune.
"""
from __future__ import annotations

from dataclasses import dataclass

MODES = ("all22", "sideline")


@dataclass(frozen=True)
class Mode:
    name: str
    frame_scale: float
    overlap: float
    buffer_first: float   # C-BIoU b1 (box grows by b on every side)
    buffer_second: float  # C-BIoU b2
    lost_seconds: float
    camera_motion: bool


ALL22 = Mode("all22", frame_scale=0.8, overlap=0.15, buffer_first=0.3, buffer_second=0.5,
             lost_seconds=1.0, camera_motion=False)
SIDELINE = Mode("sideline", frame_scale=0.6, overlap=0.25, buffer_first=0.2, buffer_second=0.4,
                lost_seconds=1.5, camera_motion=True)


def get(name: str) -> Mode:
    try:
        return {"all22": ALL22, "sideline": SIDELINE}[name]
    except KeyError:
        raise ValueError(f"unknown mode {name!r}; use one of {MODES}") from None


def make_tracker(mode: Mode, fps: float = 30.0):
    """A tracker from Roboflow ``trackers`` (Apache-2.0) set up for the mode.
    ``lost_track_buffer`` is counted in 30fps frames by that package and
    scaled to ``fps`` itself."""
    lost = round(mode.lost_seconds * 30)
    if mode.camera_motion:
        from trackers import BoTSORTTracker
        from trackers.utils.iou import BIoU

        # BoT-SORT has one IoU for every pass; use the mode's first buffer.
        return BoTSORTTracker(lost_track_buffer=lost, frame_rate=fps, enable_cmc=True,
                              iou=BIoU(buffer_ratio=mode.buffer_first))
    from trackers import CBIoUTracker

    return CBIoUTracker(lost_track_buffer=lost, frame_rate=fps,
                        buffer_ratio_first=mode.buffer_first, buffer_ratio_second=mode.buffer_second)


def wants_frame(mode: Mode) -> bool:
    """Trackers with camera motion compensation need the BGR frame."""
    return mode.camera_motion
