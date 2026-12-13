#!/bin/zsh
# Wait (up to 6 h) for the 2026NATTY drive, mount read-only, resume the rescue copy.
cd $(dirname $0)/..
for i in $(seq 1 2160); do
  D=$(diskutil list external physical 2>/dev/null | awk '/2026NATTY/{print $NF}')
  if [ -n "$D" ]; then
    [ -d /Volumes/2026NATTY ] || diskutil mount readOnly $D
    sleep 3
    [ -f /Volumes/2026NATTY/ncfa-2026-championship.mp4 ] && break
  fi
  sleep 10
done
echo "drive back at $(date)"
mv raw/ncfa-2026-championship.mp4.badchunks.log work/badchunks_first_attempt.log 2>/dev/null
python3 -u tools/rescue_copy.py /Volumes/2026NATTY/ncfa-2026-championship.mp4 raw/ncfa-2026-championship.mp4 1610612736 > work/copy2.log 2>&1
echo "copy finished: $(tail -1 work/copy2.log)"; cat raw/*.badchunks.log 2>/dev/null | grep -v slow | head
