# Player tracking: models and training

Film Room finds every player in a play, follows each one from snap to
whistle, and puts a jersey number on them, all on the iPad. This folder is
the Mac/PC side: it builds the datasets and trains the two models the app
uses. Nothing here is needed to run the app; without models the app falls
back to Apple's built-in detectors.

## The pipeline (what runs on the iPad)

| Step | Where | How |
| --- | --- | --- |
| 1. Decode the play | `App/Tracking/PlayAnalyzer.swift` | The play's clip is read at 30 analysed frames per second (every second frame of 60fps). |
| 2. Find players | `App/Tracking/PlayerDetectors.swift` | Frame shrunk by `frame_scale`, cut into overlapping tiles, each tile run through our RF-DETR model, boxes merged (`Tiling.swift`). Until that model exists: Vision's built-in human detector. |
| 3. Follow each player | `Sources/FilmRoomKit/Tracking/ByteTracker.swift` | ByteTrack in Swift. Low-confidence boxes (a player half hidden in a pile) still keep a track alive, and a player hidden for up to 1 second comes back with the same ID. Boxes are grown 1.3x before matching because drone players are small and fast. |
| 4. Jersey color | `JerseyColor.swift` | Torso color sampled every few frames, compared in Lab. Saved team colors (for example scarlet = defense, white = offense) split tracks into units; with none saved, k-means splits them in two and the coach names each group once. |
| 5. Jersey number | `App/Tracking/JerseyReaders.swift`, `JerseyNumbers.swift` | Torso crops read every few frames by our classifier (or Apple's text recognizer until it's trained). Every read is a vote; a track only gets a number with enough votes and a clear lead, and two same-color players on the field at once never share a number. Only roster numbers for that jersey color count. |
| 6. Coach fixes | `App/Views/TrackReviewSheet.swift` | Tap a box with no stat picked: "who is this?" with the roster numbers. One fix covers the whole play. |
| 7. Stats | `App/Views/TagPanel.swift` | Pick a stat, tap players' boxes on the video (or the "On the field" list). Tags still go through the NCAA rules in `StatLedger.swift`. |

Results are saved per play in `Documents/FilmRoom/Tracks/<play id>.json`,
next to the library, and removed when the play is gone.

## Setup (Mac or a Linux box with an NVIDIA GPU)

```sh
cd FilmRoom/ML
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python -m pytest            # 8 tests, about 30 seconds on CPU
```

## Spring practice plan

1. **Collect.** Fly as normal and keep the clips (MP4 from the drone).
   Vary days, light and height. 20 to 30 plays is enough to start.
2. **Pre-label frames for the detector.**
   `python -m filmroom_ml.prelabel clips/*.MP4 --every 1 --out dataset`
   pre-draws people with RF-DETR's COCO model. Open `dataset/` in a tool
   that imports COCO (CVAT, Label Studio, Roboflow), fix and add boxes,
   delete officials and sideline people, export COCO back into `dataset/`.
   About 300 to 500 frames is a reasonable first set.
3. **Train and export the detector.**
   `python -m filmroom_ml.train_detector dataset --variant nano --epochs 50`
   (a rented NVIDIA GPU makes this an hour or two), then
   `python -m filmroom_ml.export_detector runs/detector/checkpoint_best_total.pth --tile 384 672 --frame-scale 0.6`.
   This writes `App/Models/PlayerDetector.mlpackage`; run `xcodegen generate`
   and build.
4. **Build the jersey set.**
   `python -m filmroom_ml.track_clip clips/*.MP4 --weights runs/detector/checkpoint_best_total.pth`
   saves torso crops per tracked player and `crops/labels.csv`. Look at each
   track's `sheet.jpg` and type the number (or `none`, or `skip`). One
   number labels dozens of crops.
5. **Train and export the jersey classifier.**
   `python -m filmroom_ml.jersey train crops --epochs 30 --pretrained`, then
   `python -m filmroom_ml.jersey export runs/jersey/best.pt`.
6. Repeat 2 to 5 as the season goes; every correction made in the app is a
   future label.

## Tuning knobs

- `--tile` and `--frame-scale` (export): smaller scale means fewer tiles and
  faster tracking, but far players get too small. Start at 384x672 and 0.6
  (4 tiles per 1080p frame) and check far-side defenders on the iPad.
- `PlayAnalyzer.Settings` (Swift): analysed fps, how often numbers are read,
  minimum box height for reading.
- `ByteTrackSettings` (Swift): score thresholds, how long a hidden player is
  remembered, the box growth for matching.
- `NumberAssigner` (Swift): how much evidence a number needs.

## What was checked, and what wasn't

Checked here (Linux, CPU, 2026-12-11):

- rfdetr 1.13.1 exports Nano to Core ML at 384x384 and at the 16:9 tile
  384x672 (fp16): input `[1, 3, H, W]` float32 with ImageNet mean/std,
  outputs boxes `[1, 300, 4]` (normalised cx, cy, w, h) and logits
  `[1, 300, classes]`, score = sigmoid. The Swift detector is written to that
  contract (from rfdetr's `models/postprocess.py`).
- The jersey classifier trains and exports with an image input and labels
  "0" to "99" plus "none".
- Offline tracking and crop saving on a synthetic clip.

Not yet checked (needs a Mac, an iPad and real footage):

- Core ML predictions match PyTorch on device; speed on the iPad Air (M1).
  A GUESS: a few seconds per play with Nano and 4 tiles.
- How well any of this works from 40 to 60 ft. Vision's built-in human
  detector and text recognizer were made for eye-level photos and will miss
  a lot from the drone; they are a stopgap until our models are trained.
- RF-DETR's COCO weights couldn't be downloaded in this environment, so the
  export test uses an untrained model (same graph, random weights).

## Licenses

| Piece | License | Notes |
| --- | --- | --- |
| RF-DETR (rfdetr) | Apache-2.0 | Nano, Small, Medium, Large only. Atto/Femto/Pico/XL need a paid Roboflow plan. |
| trackers (ByteTrack, offline) | Apache-2.0 | The app has its own Swift ByteTrack, written from the paper and the MIT reference code. |
| supervision | MIT | Detection containers. |
| coremltools | BSD-3-Clause | |
| PyTorch, torchvision (MobileNetV3) | BSD-style | |
| Apple Vision / Core ML | Apple SDK | |
| Ultralytics YOLO | AGPL-3.0 | Not used. The parent folder's soccer project uses it; nothing from it is used here. |
