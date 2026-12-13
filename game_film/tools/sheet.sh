#!/bin/zsh
# sheet.sh START DUR OUT.jpg  -> 2 fps contact sheet, 6 wide
D=$(dirname $0)/..
$D/bin/ffmpeg -v error -ss $1 -t $2 -i $D/raw/ncfa-2026-championship.mp4 -vf "fps=2,scale=360:-1,tile=6x$(( ($2*2+5)/6 ))" -frames:v 1 -y $3 2>/dev/null
