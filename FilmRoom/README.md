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
| Import | From Photos (where DJI Fly saves downloads) or Files (SD card reader, USB drive, AirDrop, film from another team). Any frame rate; 59.94 and 60fps are handled exactly. |
| Play splitting | Scrub to the snap and tap **New play here** (or press N). Each mark starts a play. Merge or delete from a play's context menu. |
| Review | Frame-accurate seeks, 1 and 10 frame steps, drag sideways on the video to jog, ¼x / ½x / 1x / 2x, loop the current play for instant replay. |
| Tagging | Pick a stat, tap jersey numbers, Save. 1 player = solo, 2+ = assisted each. Two players on a sack = half-sack each. Tags remember the video time so you can jump back to them. |
| Play info | Hudl-style O/D/K, down, distance, yard line, play type, result, gain/loss, notes. |
| Stats | Per-player totals for one game or all games, with CSV export. |
| Storage | One local JSON file plus the video files, in the app's Documents/FilmRoom folder (visible in the Files app and Finder). |

### Keyboard (iPad Magic Keyboard or Mac)

Space play/pause · ← → one frame · Shift ← → ten frames · ↑ ↓ previous/next play · N new play here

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
  App/                     SwiftUI app (iPad + Mac)
    AppModel.swift         Library state and saving; the seam for logins/sync later
    Video/                 Import, frame-accurate playback, video layer
    Views/                 Library, film room, tag panel, roster, stats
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

- **Not compiled yet.** The cloud machine this was written on could not
  download the Swift toolchain, so neither the core package nor the app has
  been built or tested. Expect a few compile fixes on first build in Xcode.
- The frame math was checked separately: frame → time → frame round-trips
  exactly for 200,000 frames (about 55 minutes) at both 60 and 59.94 fps.
- APIs used were checked against Apple docs: zero-tolerance
  `seek(to:toleranceBefore:toleranceAfter:)`, `PhotosPicker` with a
  `Transferable` `FileRepresentation` movie, async `AVURLAsset.load`.

## Practice-day workflow (v0.1)

1. Fly and record. 2. Download the clip in DJI Fly (it lands in Photos).
3. Import from Photos, split plays, review and tag.

This is not yet live "between every rep" replay, because the drone app holds
the video until you download it. See the live-feed step below.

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
4. **Assisted tagging.** Detection and tracking on your own labeled drone
   footage, then jersey-number reading, to suggest who made the tackle.
   Avoid Ultralytics YOLO in a closed-source app unless licensed (AGPL-3.0);
   Apple's Vision / Core ML with your own model avoids that.
5. **Offense stats.** Rushing/passing/receiving from the same play tags.
