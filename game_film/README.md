# Game film: broadcast game to play-by-play clips

Turns a full broadcast or livestream game (one fixed sideline camera with a
score bug, like the CCSM stream of the NCFA 2026 title game) into one clip per
play, then feeds the clips to the detector training in `FilmRoom/ML`.
Everything except `tools/` is gitignored: video, clips, datasets and model
runs never go in git.

## Setup (Mac)

```sh
cd FilmRoom/ML && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt imageio-ffmpeg
cd ../../game_film && mkdir -p bin
ln -sf "$(../FilmRoom/ML/.venv/bin/python -c 'import imageio_ffmpeg;print(imageio_ffmpeg.get_ffmpeg_exe())')" bin/ffmpeg
swiftc -O tools/scorebug_ocr.swift -o bin/scorebug_ocr
```

Put the game at `raw/ncfa-2026-championship.mp4` (or edit `V=` in `tools/run_game.sh`).

## Run

```sh
tools/run_game.sh            # whole file
tools/run_game.sh 2000 3470  # a time range in seconds
```

| Step | Tool | What it does |
| --- | --- | --- |
| Score bug | `scorebug_ocr.swift`, `parse_bug.py` | Apple Vision reads the top band twice a second: teams, score, quarter, clock, "2nd & 9 on 46". |
| Player motion | `flow.py` | Dense optical flow at 320x180, camera pan/zoom fitted and removed, 97th percentile of what's left. Quiet when players are set, a burst at the snap. |
| Plays | `segment.py` | Snap = burst after a quiet pre-snap moment; end = motion settles. Checked against score bug updates; extra bursts before one update (huddle breaks, shifts), plays with no score bug, and long runs go to review. 4th-down plays keep the kick and return. |
| Cut | `cut_clips.py` | Snap -1 s to end +1 s, re-encoded on the Mac's hardware H.264 encoder so the start is frame accurate (stream copy would start at the previous keyframe). |
| Review | `clips/<game>/REVIEW.md` | Every doubtful cut with its video time and reason. |

Then pre-label and fine-tune (sideline mode):

```sh
cd FilmRoom/ML
.venv/bin/python -m filmroom_ml.prelabel ../../game_film/clips/ncfa2026/plays/*.mp4 --every 0.5 --mode sideline --out ../../game_film/datasets/ncfa2026_det
.venv/bin/python -m filmroom_ml.train_detector ../../game_film/datasets/ncfa2026_det --variant nano --epochs 12 --output-dir ../../game_film/runs/det_ncfa2026
```

`rescue_copy.py` copies a big file off a flaky USB stick in 8 MB chunks, can
resume from a byte offset, and logs slow or unreadable chunks.

## Limits

Checked on the first 25 minutes of the NCFA 2026 title game only (1st quarter):
26 confident plays and 17 review cuts, against about 34 plays the score bug
shows. Tuned thresholds (`--quiet`, `--burst`, `--settle` in `segment.py`)
may need adjusting for other broadcasts. The pre-labels are RF-DETR's COCO
"person" boxes, so they include officials and sideline people until someone
corrects them. Broadcast footage can carry usage limits: keep it for team use.
