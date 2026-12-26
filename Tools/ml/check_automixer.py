"""Checks the new engine's plans on real audio: do the kicks of both songs fall together, is the
swap on a bar line, and is the old song gone when the overlap ends?

    .venv/bin/python check_automixer.py HOME PLANS.json      (PLANS from `automix plan`)
"""
import glob
import json
import sys

import numpy as np

from transition_songs import RATE, decode

home, plans = sys.argv[1], json.load(open(sys.argv[2]))
kicks = {}


def onsets(song):
    """How strongly low (30-150 Hz) and all sound begins, every 5 ms."""
    if song not in kicks:
        path = glob.glob(f"{glob.escape(home)}/Media/{song}.*")
        if not path:
            return None
        x = decode(path[0], RATE)
        hop, size = RATE // 200, 1024
        frames = np.lib.stride_tricks.sliding_window_view(np.pad(x, (size // 2, size)), size)[: len(x)][::hop]
        level = []
        for part in range(0, len(frames), 8000):
            level.append(np.abs(np.fft.rfft(frames[part: part + 8000] * np.hanning(size), axis=1)))
        level = np.concatenate(level)
        f = np.fft.rfftfreq(size, 1 / RATE)
        out = []
        for lo, hi in ((30, 150), (150, 6000)):
            band = np.log1p(20 * level[:, (f >= lo) & (f < hi)]).mean(1)
            out.append(np.maximum(np.diff(band, prepend=band[0]), 0))
        kicks[song] = np.array(out)
    return kicks[song]


def value(points, x):
    return np.interp(x, [p["x"] for p in points], [p["y"] for p in points])


groups, bad = {}, []
for row in plans:
    g = groups.setdefault(row["group"], {"n": 0, "blend": 0, "lag": [], "stretch": [], "enter": [], "left": []})
    g["n"] += 1
    if not row["plans"]:
        continue
    p = row["plans"][0]
    name = f"{row['a']} > {row['b']}"
    end = value(p["outgoing"]["volume"]["points"], 1.0)
    if end > 0.001:
        bad.append(f"{name}: old song still at {end:.2f} when the overlap ends")
    if p["outStart"] < 0 or p["inPoint"] < 0:
        bad.append(f"{name}: starts outside the song")
    if not p["sync"]:
        continue
    g["blend"] += 1
    g["stretch"].append(abs(p["periodB"] / p["periodA"] - 1))
    g["enter"].append(p["inPoint"])
    a, b = onsets(row["a"]), onsets(row["b"])
    if a is None or b is None:
        continue
    # Onsets of each song on a common clock counted in beats, from two bars before the overlap's
    # start to one after its end, then the shift at which they agree best.
    beat = np.arange(-4, p["beats"] + 4, 1 / 48)
    def read(x, start, period):
        at = (start + beat * period) * 200
        rows = np.array([np.interp(at, np.arange(x.shape[1]), r, left=0, right=0) for r in x])
        rows = np.array([np.convolve(r, np.ones(3) / 3, "same") for r in rows])
        rows -= rows.mean(1, keepdims=True)
        return rows / (np.linalg.norm(rows, axis=1, keepdims=True) + 1e-9)
    x, y = read(a, p["outStart"], p["periodA"]), read(b, p["inPoint"], p["periodB"])
    shifts = range(-24, 25)                      # half a beat either way
    like = np.array([(x[:, 24: -24] * np.roll(y, s, 1)[:, 24: -24]).sum() for s in shifts])
    best = shifts[int(like.argmax())] / 48
    g["lag"].append((abs(best), like[24] / (like.max() + 1e-9)))
print("group           pairs  blended  kicks within 1/12 beat  median stretch  >12 %   enters after 20 s")
for name, g in list(groups.items()):
    lag = g["lag"]
    ok = np.mean([l <= 1 / 12 or r > 0.9 for l, r in lag]) if lag else 0
    print(f"{name[:15]:15} {g['n']:5}  {g['blend'] / g['n']:6.0%}  {ok:14.0%} of {len(lag):3}  {np.median(g['stretch'] or [0]):14.1%}  "
          f"{np.mean(np.array(g['stretch'] or [0]) > 0.12):6.0%}  {np.mean(np.array(g['enter'] or [0]) > 20):10.0%}")
print(len(bad), "problems")
print("\n".join(bad[:20]))
