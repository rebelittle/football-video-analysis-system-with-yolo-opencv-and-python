# Film Room (v0.1)

An iPad-first SwiftUI app (also runs on Mac) for club football film review and
per-defender stat entry. Replaces the Hudl workflow for one team: import all-22
film, split it into plays, review frame by frame, and tag tackles, sacks,
half-sacks, pass breakups and INTs against a roster.

The Python project in the parent folder (a soccer YOLO/OpenCV tracker) was used
only as design reference. No code from it is used here.

## What v0.1 does

| Area | What works |
| --- | --- |
| Practices and games | A practice or game is a set of clips played back to back on one timeline. With **Each clip is one play** on (the default), every drone clip becomes a play, which fits starting and stopping the drone for each rep. Turn it off for one long recording or another team's game film and split plays by hand. |
| Import | Pick many clips at once from Photos (where DJI Fly saves downloads) or Files (SD card reader, USB drive, AirDrop). Clips are put in recording order when the files carry a date. Any frame rate; 59.94 and 60fps are handled exactly. |
| Between reps | In the film room, **Add clips** (top toolbar) adds the clip you just saved; it becomes the next play and starts playing. |
| Storage | Long-press a play and choose **Delete clip video** to free space (removes that clip's plays and tags; asks first). |
| Play splitting | Scrub to the snap and tap **New play** (N). After the whistle, tap **End play** (E) so replays skip the huddle. Merge or delete from a play's context menu. |
| Review | 16:9 video with hideable side panels and full screen (F). Whole-film timeline with every play marked (tap to jump), a fine scrub bar for the current play (tap to jump), frame-accurate 1 and 10 frame steps, drag sideways on the video to jog, ¼x to 2x. **Loop** and **Autoplay** toggles control what happens when you pick a play. |
| Undo | Undo/redo for tags, play marks, play info and roster edits (toolbar buttons or Cmd-Z). Deleting a team or film asks first and can't be undone. |
| Tagging | Pick a stat, tap jersey numbers, Save. 1 player = solo, 2+ = assisted each. Two players on a sack = half-sack each. Tags remember the video time so you can jump back to them. |
| Play info | Hudl-style O/D/K, down, distance, yard line, play type, result, gain/loss, notes. |
| Stats | Per-player totals for one game or all games, with CSV export. |
| Storage | One local JSON file plus the video files, in the app's Documents/FilmRoom folder (visible in the Files app and Finder). |

## Player tracking (v0.4, needs a Mac build and real footage to check)

Tap **Track players** in the tag panel (or the **...** menu, which can also
track every play, or track new clips as they're added). The app finds each
player, follows them through the play, and puts their jersey number on a
box over the video:

- **Tag by tapping the video.** Pick a stat, then tap the players' boxes.
  Players the tracker found are also listed under **On the field**.
- **Fix numbers.** With no stat picked, tap a box to say who it is; that
  fixes the whole play. **Fix numbers** lists every tracked player,
  unnumbered ones first.
- **Jersey colors.** The first time, say which jersey color is offense,
  defense or the opponent. Saved for the team.
- **Camera view.** Each practice or game is **All-22** (drone behind the
  QB, whole field) or **Sideline** (high sideline view). Tracking is tuned
  for each; pick it when importing, or change it in a play's tracking
  sheet and track again. The tuning is a starting point until it's
  checked on real film; see "Tracking modes" in [ML/README.md](ML/README.md).

Until our own models are trained (see [ML/README.md](ML/README.md)), the
app uses Apple's built-in person detector and text recognizer, which were
not made for players seen from 40+ feet up, so expect missed players and
lots of blank numbers at first.

### Keyboard (iPad Magic Keyboard or Mac)

Space play/pause · ← → one frame · Shift ← → ten frames · ↑ ↓ previous/next play · N new play · E end play · F full screen · Cmd-Z undo

## Stat rules

From the NCAA Football Statisticians' Manual, Basic Interpretations No. 18
([PDF](https://s3.amazonaws.com/fs.ncaa.org/Docs/stats/Stats_Manuals/Football.pdf)):

- Total tackles = solo + assisted
- Total TFL = solo TFL + ½ assisted TFL
- Total sacks = solo sacks + ½ assisted sacks (a half-sack is one assisted sack)
- A sack also credits a tackle and a TFL (Section 3 Art. 10 A.R. 5). If you also tap Tackle or TFL for the same player on that play, it is not counted twice.
- PBU, INT, FF and FR go to one player only.

Code: `Sources/FilmRoomKit/StatLedger.swift`.

## Layout

```
FilmRoom/
  Package.swift            FilmRoomKit: models, frame math, play splitting, stat rules, JSON store, CSV
  Sources/FilmRoomKit/     Foundation only, so it builds and tests on Linux too
  Tests/FilmRoomKitTests/  Unit tests for the above
    Tracking/              ByteTrack, tiling, jersey colors, number voting, per-play tracking files
  App/                     SwiftUI app (iPad + Mac)
    AppModel.swift         Library state and saving; the seam for logins/sync later
    Video/                 Import, frame-accurate playback, video layer
    Tracking/              Detectors (RF-DETR Core ML, Vision), jersey readers, play analyzer
    Views/                 Library, film room, tag panel, roster, stats, box overlay, fix-numbers sheet
  ML/                      Python: datasets, training and Core ML export for the two models
  project.yml              XcodeGen spec for the iOS + macOS app target
```

## Build and run (on a Mac with Xcode 15 or newer)

```sh
brew install xcodegen
cd FilmRoom
swift test                       # core logic tests
xcodegen generate
open FilmRoom.xcodeproj           # pick your iPad or "My Mac" and Run
```

Set your Apple ID team under Signing & Capabilities, and change the
`bundleIdPrefix` in `project.yml` to your own.

### Verification status

- 2026-12-11, v0.1 (commit b9097f1): built with Xcode 27.2 and ran on the
  iPad Air 11-inch simulator. 16/16 core tests passed; a 60fps test video
  imported at 60.00 fps; frame steps landed on the burned-in frame number;
  a shared sack gave 0.5 each; plays and tags survived reopening.
- v0.2.2 (commit 43fc978): film screen polish, end-of-play marks, undo,
  portrait layout. 18/18 tests; every layout check passed in landscape and
  portrait on the iPad Air 11-inch simulator.
- v0.3.1 (commit 9dcf376): clips. 23/23 tests, all clip checks passed on
  the iPad Air 11-inch simulator.
- v0.4 (player tracking, commit 0b4678e): 46/46 core tests and a clean
  iPad simulator build (Xcode 27.2). The Python side (ML/) passes its 8
  tests. Not yet run on real drone footage or a physical iPad.

## Practice-day workflow

1. Start recording at the line, stop after the whistle.
2. Save the clip in DJI Fly (it lands in Photos).
3. In Film Room, tap **Add clips**, pick it: it becomes the next play and plays right away. Tag it, then fly the next rep.

This is not yet live replay straight from the drone feed, because the drone
app holds the clip until you save it. See the live-feed step below.

## Later (marked, not built)

1. **Live replay from the drone feed (GUESS, needs hardware testing).**
   iPadOS 17 can read USB video capture devices (UVC) through AVFoundation
   ([WWDC23 "Support external cameras in your iPadOS app"](https://developer.apple.com/videos/play/wwdc2023/10106)).
   If the drone's controller has a video output, a USB capture card into the
   iPad could let this app record the feed itself and split plays live. Which
   DJI controllers have video out needs checking before buying gear.
2. **Team logins.** Sign in with Apple plus a shared backend (CloudKit shared
   database or a small server) so players see their team's film and coaches
   control who sees what. `AppModel` is the only place that touches storage,
   so the views do not change.
3. **Auto play splitting.** Detect the snap from motion (players set, then
   everyone moves at once) and suggest marks to confirm.
4. **Assisted tagging.** Started in v0.4 (player tracking). Next: find the
   ball carrier and suggest who made the tackle.
5. **Offense stats.** Rushing/passing/receiving from the same play tags.
