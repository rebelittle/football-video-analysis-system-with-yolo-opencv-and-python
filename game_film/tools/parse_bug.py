"""Parse score bug OCR TSV into a clean per-sample state table.
Each line: time \t x:text | x:text ...
Output columns: t, visible, quarter, clock(sec), down, dist, yardline, away, home
"""
import re, csv, sys

DOWN = re.compile(r"\b(1st|2nd|3rd|4th)\s*&\s*(\d{1,2}|goal|g|inches|in)\b(?:\s*on\s*([A-Z]{0,4}\s*\d{1,2}))?", re.I)
CLOCK = re.compile(r"(?<!\d)(\d{1,2}:\d{2}|:\d{2}(?:\.\d)?)(?!\d)")
QTR = re.compile(r"^(1st|2nd|3rd|4th|OT|Half|Final|End)\b", re.I)


def clock_sec(s):
    if s.startswith(":"):
        return float(s[1:])
    m, sec = s.split(":")
    return int(m) * 60 + int(sec)


def parse_line(t, payload):
    parts = []
    for p in payload.split(" | "):
        if ":" in p and p.split(":", 1)[0].isdigit():
            x, txt = p.split(":", 1)
            parts.append((int(x), txt.strip()))
    row = dict(t=float(t), visible=0, quarter="", clock="", down="", dist="", yardline="", away="", home="", raw=payload)
    names = " ".join(txt for _, txt in parts).upper()
    if "COPPIN" in names or "OHIO" in names:
        row["visible"] = 1
    # scores: lone integers right after team names
    nums = [(x, txt) for x, txt in parts if re.fullmatch(r"\d{1,2}", txt)]
    if len(nums) >= 2:
        row["away"], row["home"] = nums[0][1], nums[1][1]
    for x, txt in parts:
        m = DOWN.search(txt)
        if m and not row["down"]:
            row["down"], row["dist"] = m.group(1).lower(), m.group(2).lower()
            row["yardline"] = (m.group(3) or "").replace(" ", "")
            continue
        q = QTR.match(txt)
        if q and not row["quarter"] and x < 1500:
            row["quarter"] = q.group(1)
        c = CLOCK.search(txt)
        if c and not row["clock"]:
            row["clock"] = clock_sec(c.group(1))
    return row


def main(src, dst):
    rows = []
    with open(src) as f:
        for line in f:
            t, _, payload = line.rstrip("\n").partition("\t")
            rows.append(parse_line(t, payload))
    with open(dst, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader(); w.writerows(rows)
    vis = sum(r["visible"] for r in rows)
    print(f"{len(rows)} samples, bug visible in {vis}, with down&dist in {sum(1 for r in rows if r['down'])}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
