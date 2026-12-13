#!/bin/zsh
# Whole pipeline for one game file: score bug OCR, player motion, play detection,
# clip cutting, pre-labeling and detector fine-tuning (sideline mode).
# Usage: tools/run_game.sh [START_SEC] [END_SEC]
set -e
cd $(dirname $0)/..
G=$PWD; PY=$G/../FilmRoom/ML/.venv/bin/python
V=raw/ncfa-2026-championship.mp4
S=${1:-0}; E=${2:-0}
TAG=${S}_${E}
[ "$E" = 0 ] && EARG="" || EARG="$E"
echo "== OCR"; bin/scorebug_ocr $V work/ocr_$TAG.tsv 15 $S $EARG | tail -1
python3 tools/parse_bug.py work/ocr_$TAG.tsv work/bug_$TAG.csv
echo "== motion"; $PY tools/flow.py $V work/flow_$TAG.npz --ss $S $( [ "$E" != 0 ] && echo --to $E ) | tail -1
echo "== plays"; $PY tools/segment.py work/flow_$TAG.npz work/bug_$TAG.csv work/plays_$TAG.csv | head -1
echo "== cut"
python3 - <<EOF
import csv
R=list(csv.DictReader(open("work/plays_$TAG.csv")))
for sub,keep in (("plays",False),("review",True)):
    with open(f"work/cut_{sub}_$TAG.csv","w",newline="") as f:
        w=csv.DictWriter(f,fieldnames=["n","name","start","end"]); w.writeheader()
        for r in R:
            if bool(r["review"])==keep: w.writerow({k:r[k] for k in ["n","name","start","end"]})
EOF
$PY tools/cut_clips.py $V work/cut_plays_$TAG.csv clips/ncfa2026/plays | tail -1
$PY tools/cut_clips.py $V work/cut_review_$TAG.csv clips/ncfa2026/review | tail -1
echo "done $TAG"
