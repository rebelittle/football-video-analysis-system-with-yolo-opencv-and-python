"""Find plays from the camera-compensated player-motion signal (flow.py) and
name them from the score bug (parse_bug.py).

Snap: player motion goes from a quiet pre-snap baseline to a sustained burst.
End: motion settles back down (players stop, whistle). Clip = snap-1s .. end+1s.
Each play is checked against the score bug: the state shown just before the
snap names the play, and a bug change after it confirms it. Anything that
doesn't line up is marked uncertain for a human to check.

python segment.py flow.npz bug.csv out_plays.csv [--offset-from-game]"""
import argparse, csv, numpy as np

p = argparse.ArgumentParser(); p.add_argument("flow"); p.add_argument("bug"); p.add_argument("out")
p.add_argument("--quiet", type=float, default=1.6, help="pre-snap baseline must be below this")
p.add_argument("--burst", type=float, default=3.3, help="motion must rise above this")
p.add_argument("--sustain", type=float, default=2.0, help="seconds the burst must last")
p.add_argument("--settle", type=float, default=2.4, help="play over when 1 s mean motion drops below")
a = p.parse_args()

F = np.load(a.flow); fps = float(F["fps"]); t0 = float(F["t0"])
res = F["res"].astype(float); cam = F["cam"].astype(float); green = F["green"].astype(float)
n = len(res); t = t0 + np.arange(n) / fps


def smooth(x, sec):
    k = max(1, int(sec * fps)); return np.convolve(x, np.ones(k) / k, mode="same")


r05 = smooth(res, 0.5); r1 = smooth(res, 1.0); camS = smooth(cam, 1.0)

bug = [r for r in csv.DictReader(open(a.bug))]
bt = np.array([float(r["t"]) for r in bug])


def bug_state(at, before=True):
    """Most common readable state in the 3 s window before (or after) time at."""
    if before: m = (bt > at - 3) & (bt <= at)
    else: m = (bt >= at) & (bt < at + 3)
    states = [(r["down"], r["dist"], r["yardline"]) for r, k in zip(bug, m) if k and r["down"]]
    clocks = [r for r, k in zip(bug, m) if k and r["quarter"]]
    if not states: return None, None
    s = max(set(states), key=states.count)
    c = clocks[-1] if clocks else None
    return s, c


plays = []
r1s = smooth(res, 1.0)
i = int(4 * fps)
while i < n - int(3 * fps):
    if r05[i] > a.burst and r05[i - 1] <= a.burst:
        look = r1s[i - int(4 * fps):i - int(0.3 * fps)]
        base = float(look.min())
        follow = float(r05[i:i + int(2.5 * fps)].mean())
        if base < a.quiet and follow > a.burst * 0.75:
            # snap: walk back to where motion left the pre-snap baseline
            s = i
            while s > i - int(1.5 * fps) and r05[s - 1] > base * 1.4 + 0.3: s -= 1
            j = i + int(max(2.0, a.sustain) * fps)
            jl = j
            while jl < n - 1 and r1[jl] > a.settle and (jl - i) < 25 * fps: jl += 1
            pk = float(r05[i:i + int(3 * fps)].max())
            stop = max(a.settle, 0.35 * pk)
            while j < n - 1 and r1[j] > stop and (j - i) < 25 * fps:
                j += 1; pk = max(pk, r05[j]); stop = max(a.settle, 0.35 * pk)
            plays.append(dict(snap=t[s], end=t[j], peak=float(r05[i:j + 1].max()), long=(jl - i) >= 25 * fps, end_long=t[jl],
                              base=base))
            i = j + int(2 * fps); continue
    i += 1

# stable score bug states (same reading 3 samples in a row) and the times they change
seq = [(float(r["t"]), (r["down"], r["dist"], r["yardline"]) if r["down"] else None,
        r["quarter"], r["clock"]) for r in bug]
stable = []  # (t, state, quarter, clock)
for k in range(len(seq) - 2):
    st = seq[k][1]
    if st and st == seq[k + 1][1] == seq[k + 2][1] and (not stable or stable[-1][1] != st):
        stable.append(seq[k])
changes = []  # collapse field-by-field operator edits within 10 s into one update
for k in range(1, len(stable)):
    if not changes or stable[k][0] - changes[-1] > 10: changes.append(stable[k][0])
changes = np.array(changes)


def state_before(at):
    c = [x for x in stable if x[0] <= at]
    return c[-1] if c else None


bug_seen = bt[[bool(r["visible"]) for r in bug]] if len(bug) else np.array([])
for pl in plays:
    nxt = changes[changes > pl["snap"] + 1]
    pl["change"] = float(nxt[0]) if len(nxt) and nxt[0] - pl["snap"] < 60 else None
    pl["score"] = pl["peak"] * (pl["end"] - pl["snap"])
    pl["notes"] = []
    near = bug_seen[(bug_seen > pl["snap"] - 10) & (bug_seen < pl["snap"] + 10)] if len(bug_seen) else []
    if len(near) == 0: pl["notes"].append("no score bug on screen (kickoff, replay or break?)")
    elif pl["change"] is None: pl["notes"].append("score bug did not update within 60 s")
    if pl["long"]: pl["notes"].append("motion ran 25 s+ (kick/punt return or camera move?)")
# several bursts before the same bug update: keep the biggest, review the rest
groups = {}
for pl in plays:
    if pl["change"] is not None: groups.setdefault(pl["change"], []).append(pl)
for g in groups.values():
    best = max(g, key=lambda p: p["score"])
    close = [p for p in g if p is not best and p["score"] > 0.5 * best["score"]]
    if close:
        best["notes"].append("another motion burst of similar size before the same bug update; not sure which is the snap")
    for pl in g:
        if pl is not best:
            pl["notes"].append(f"extra motion burst before the same bug update as the play at {best['snap']:.1f} s (huddle break, shift or false start?)")


def hms(x):
    x = int(x); return f"{x // 3600}h{x % 3600 // 60:02d}m{x % 60:02d}s"


rows = []; k = 0; rk = 0
for pl in plays:
    sb = state_before(pl["snap"])
    if sb and sb[1][0] == "4th" or not sb:
        pl["end"] = pl["end_long"]  # punts, field goals, kickoffs: keep the return
    if sb:
        st, q, cs = sb[1], sb[2] or "Q", sb[3]
        clock = f"{int(float(cs)) // 60:02d}{int(float(cs)) % 60:02d}" if cs != "" else "xxxx"
        dd = f"{st[0]}-and-{st[1]}-on-{st[2] or 'x'}"
        qq = {"1st": "Q1", "2nd": "Q2", "3rd": "Q3", "4th": "Q4"}.get(q, q)
        desc = f"{qq}_{clock}_{dd}"
    else:
        desc = "noscorebug"
    if pl["notes"]:
        rk += 1; name = f"R{rk:03d}_at_{hms(pl['snap'])}_{desc}"
    else:
        k += 1; name = f"{k:03d}_{desc}"
    rows.append(dict(name=name, start=f"{max(0, pl['snap'] - 1):.2f}", end=f"{pl['end'] + 1:.2f}",
                     snap=f"{pl['snap']:.2f}", whistle=f"{pl['end']:.2f}", video_time=hms(pl["snap"]),
                     review="; ".join(pl["notes"])))
for i, r in enumerate(rows, 1): r["n"] = i
with open(a.out, "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=["n", "name", "start", "end", "snap", "whistle", "video_time", "review"])
    w.writeheader(); w.writerows(rows)
print(f"{k} confident plays, {rk} for review")
for r in rows: print(r["name"], r["snap"], r["whistle"], r["review"])
