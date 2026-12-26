"""Trains the new AutoMix engine's choice of where to leave one song and enter the next.

    .venv/bin/python train_automixer.py FEATURES.json ALIGNED-PAIRS.tsv [OLD-ENGINE.tsv]

The reference transitions (`transition_songs.py align`) say at which moment of both full songs the
hand-over happens. For every pair, all (bar of A, bar of B) combinations compete in one softmax, and
the weights are fitted so that the reference one wins (conditional logit with an L2 penalty). Tests
are on pairs left out of training together with every pair that shares a song with them.
"""
import json
import sys

import numpy as np
import torch

from transition_songs import FOUND, OUT

torch.set_num_threads(6)
CROSSFADE = 12.0       # leaving within this of A's end and entering within CROSSFADE / 2 of B's start is
FORCED = 0.0           # what a player's crossfade does anyway: nobody chose the place, so it teaches nothing
ROOM = 5.5             # seconds of the new song heard before the swap in a blend
DROP = 2.0             # a drop starts the new song this close to its first bar line
NEAR = 1.0             # bars
MIXED = {"WkkIdwL8Tik", "TqWShQvJBmU", "f7jZoHs3QfY", "_jlLI7z2WHg", "_-a5-wCNRuM"}     # every transition in these was placed by AutoMix or a DJ


def hand_over(r):
    """Video time at which the second song takes over: the bass swap when it is clear, else where the
    louder song changes, else the middle of the matched stretches."""
    curve = r["curve"]
    t = np.array(curve["times"])
    middle = (r["runA"]["end"] + r["runB"]["start"]) / 2
    sure = [np.interp(t, [p[0] for p in path], [p[1] for p in path]) for path in (r["pathA"], r["pathB"])]
    level = {}
    for side, like, where in (("a", sure[0], t < middle - 2), ("b", sure[1], t > middle + 2)):
        ok = where & (like > 0.35)
        if ok.sum() < 20:
            return middle, 0.0
        for band in ("low", "mid", "high"):
            values = np.array(curve[f"{side}_{band}"])
            usual = np.median(values[ok])
            if usual <= 0:
                return middle, 0.0
            level[side + band] = np.clip(values / usual, 0, 1.2)
    best = (0.0, middle)
    for bands, trust in ((("low",), 1.0), (("low", "mid", "high"), 0.9)):
        s = np.mean([level["a" + b] - level["b" + b] for b in bands], 0)
        total = np.concatenate([[0], np.cumsum(s)])
        w = 60
        for i in range(w, len(t) - w):
            if abs(t[i] - middle) < 9:
                clear = trust * (2 * total[i] - total[i - w] - total[i + w]) / (2 * w)
                best = max(best, (clear, t[i]))
    return (best[1], best[0]) if best[0] > 0.45 else (middle, best[0])


def truths():
    found = json.loads(FOUND.read_text())
    best = {}
    for line in OUT.read_text().splitlines():
        r = json.loads(line)
        if "problem" in r:
            continue
        t, clear = hand_over(r)
        at = [float(np.interp(t, [p[0] for p in path], [p[2] for p in path])) for path in (r["pathA"], r["pathB"])]
        key = (found[r["from"]][0]["id"], found[r["to"]][0]["id"])
        quality = clear + 0.5 * min(r["a"]["like"], r["b"]["like"])
        if key not in best or quality > best[key]["quality"]:
            best[key] = {"a": at[0], "b": at[1], "clear": clear, "quality": quality, "video": r["video"],
                         "name": f"{r['from']} > {r['to']}", "lengthA": r["lengthA"]}
    return best


def load(path, style="blend"):
    """The pairs of one style. A blend plays the new song under the old one before the swap. A drop, as
    DJs mix, starts the new song on its first bar line at full level; only the old song's bar is chosen."""
    known = truths()
    rows = []
    for p in json.load(open(path)):
        truth = known.get((p["a"], p["b"]))
        if not truth:
            continue
        ta, tb = np.array(p["timeA"]), np.array(p["timeB"])
        barA, barB = np.median(np.diff(ta)), np.median(np.diff(tb))
        da, db = np.abs(ta - truth["a"]) / barA, np.abs(tb - truth["b"]) / barB
        if da.min() > 3 or db.min() > 3:
            continue
        # The truth is a moment; bars around it share the credit.
        share = np.exp(-0.5 * (da[:, None] / NEAR) ** 2) * np.exp(-0.5 * (db[None, :] / NEAR) ** 2)
        left = truth["lengthA"] - truth["a"]
        if style == "blend":
            room = (tb - tb[0] >= ROOM)[None, :] & (truth["lengthA"] - ta >= 2.0)[:, None]
            belongs = truth["b"] >= ROOM and left >= 1.5
        else:
            room = (np.arange(len(tb)) == 0)[None, :] & (truth["lengthA"] - ta >= 2.0)[:, None]
            # A player's own crossfade also starts at the top, but nobody chose where to leave.
            belongs = abs(truth["b"] - tb[0]) < DROP and left >= 1.5 and (left > CROSSFADE or truth["video"] in MIXED)
            share = np.repeat(np.exp(-0.5 * (da[:, None] / NEAR) ** 2), len(tb), 1)
        share = share * room
        if not belongs or share.sum() < 0.05:
            continue
        forced = left < CROSSFADE and truth["b"] < CROSSFADE / 2 and truth["video"] not in MIXED
        n, m = len(ta), len(tb)
        rows.append(dict(p, truth=truth, weight=FORCED if forced else 1.0, forced=forced, da=da, db=db,
                         A=torch.tensor(p["sideA"], dtype=torch.float32), B=torch.tensor(p["sideB"], dtype=torch.float32),
                         P=torch.tensor(p["pair"], dtype=torch.float32).reshape(n, m, -1),
                         room=torch.tensor(room),
                         share=torch.tensor(share / share.sum(), dtype=torch.float32)))
    return rows


def score(row, w):
    ka, kb = row["A"].shape[1], row["B"].shape[1]
    s = (row["A"] @ w[:ka])[:, None] + (row["B"] @ w[ka:ka + kb])[None, :] + row["P"] @ w[ka + kb:]
    return s.masked_fill(~row["room"], -1e4)


def fit(rows, penalty):
    size = rows[0]["A"].shape[1] + rows[0]["B"].shape[1] + rows[0]["P"].shape[2]
    w = torch.zeros(size, requires_grad=True)
    step = torch.optim.LBFGS([w], lr=0.8, max_iter=80, line_search_fn="strong_wolfe")

    def loss():
        step.zero_grad()
        total = penalty * (w ** 2).sum()
        for row in rows:
            total = total - row["weight"] * (row["share"] * torch.log_softmax(score(row, w).flatten(), 0).reshape(row["share"].shape)).sum()
        total.backward()
        return total
    step.step(loss)
    return w.detach()


def judge(row, w):
    s = score(row, w)
    flat = s.flatten()
    allowed = row["room"].numpy()
    db = np.where(allowed.any(0), row["db"], np.inf)
    truth = (np.argmin(row["da"]), np.argmin(db))
    around = s[max(0, truth[0] - 1): truth[0] + 2, max(0, truth[1] - 1): truth[1] + 2].max()
    rank = float((flat > around).float().mean())
    top = np.unravel_index(int(flat.argmax()), s.shape)
    return {"rank": rank, "dA": abs(row["timeA"][top[0]] - row["truth"]["a"]), "dB": abs(row["timeB"][top[1]] - row["truth"]["b"]),
            "hitA": row["da"][top[0]] <= 2.1, "hitB": row["db"][top[1]] <= 2.1, "top": top}


def summary(name, rows, results):
    def line(label, keep):
        got = [r for r, k in zip(results, keep) if k]
        if got:
            print(f"{name:12} {label:10} n={len(got):3}  A within 2 bars {np.mean([g['hitA'] for g in got]):4.0%}  "
                  f"B within 2 bars {np.mean([g['hitB'] for g in got]):4.0%}  both {np.mean([g['hitA'] and g['hitB'] for g in got]):4.0%}  "
                  f"median off A {np.median([g['dA'] for g in got]):5.1f} s  B {np.median([g['dB'] for g in got]):5.1f} s"
                  + (f"  true choice in best {np.median([g['rank'] for g in got]):.2%}" if "rank" in got[0] else ""))
    line("chosen", [not r["forced"] for r in rows])
    line("apple", [r["truth"]["video"] == "WkkIdwL8Tik" for r in rows])
    line("other", [not r["forced"] and r["truth"]["video"] != "WkkIdwL8Tik" for r in rows])
    line("gapless", [r["forced"] for r in rows])


if __name__ == "__main__":
    names = [l.strip() for l in open("../../Sources/Metrolist/Mix/AutoMixer.swift") if l.strip().startswith('"')]
    names = [n for l in names for n in l.replace('"', "").strip(", ").split(", ")]
    old = {}
    if len(sys.argv) > 3 and not sys.argv[3].startswith("--"):
        for line in open(sys.argv[3]):
            f = line.rstrip("\n").split("\t")
            if len(f) > 8 and f[6] not in ("", "out"):
                old[(f[1], f[2])] = (float(f[6]), float(f[8]), f[4] == "1", int(f[5]))
    learned = {}
    for style, penalties in (("blend", (0.05, 0.2, 0.5)), ("drop", (0.2, 0.5, 1.0))):
        rows = load(sys.argv[1], style)
        print(f"\n{style}: {len(rows)} pairs")
        if old:
            got = []
            for r in rows:
                out, enter, sync, beats = old[(r["a"], r["b"])]
                half = (beats * 60 / r["bpmA"] if sync else 7) / 2      # the earlier engine swaps the bass halfway
                dA, dB = abs(out + half - r["truth"]["a"]), abs(enter + half - r["truth"]["b"])
                got.append({"dA": dA, "dB": dB, "hitA": dA <= 2.1 * np.median(np.diff(r["timeA"])), "hitB": dB <= 2.1 * np.median(np.diff(r["timeB"]))})
            summary("earlier", rows, got)
        end = [judge(r, torch.tensor([-1.0 if n == "aLeft90" else 0.0 for n in names])) for r in rows]
        summary("at the end", rows, end)
        for penalty in penalties:
            results = [None] * len(rows)
            # Folds: pairs that share a song with a test pair never train its model.
            order = np.random.default_rng(1).permutation(len(rows))
            for fold in np.array_split(order, 10):
                held = {s for i in fold for s in (rows[i]["a"], rows[i]["b"])}
                w = fit([r for r in rows if r["a"] not in held and r["b"] not in held], penalty)
                for i in fold:
                    results[i] = judge(rows[i], w)
            summary(f"new p={penalty}", rows, results)
            if "--list" in sys.argv and penalty == penalties[1]:
                for r, g in zip(rows, results):
                    print(f"    {r['truth']['name'][:62]:62} A {r['truth']['a']:6.1f}/{r['truth']['lengthA']:.0f} B {r['truth']['b']:5.1f}"
                          f"  | new A {r['timeA'][g['top'][0]]:6.1f} B {r['timeB'][g['top'][1]]:5.1f}  rank {g['rank']:.2%}")
        learned[style] = (fit(rows, penalties[1]).tolist(), len(rows))
    lines = ["// Written by Tools/ml/train_automixer.py. Do not edit by hand. Order of AutoMixer.names.", "extension AutoMixer {"]
    for style, name in (("blend", "weights"), ("drop", "dropWeights")):
        w, count = learned[style]
        lines += [f"    /// Learned from {count} {style}s.", f"    static let {name}: [Double] = ["]
        lines += [f"        {x:.4f}, // {n}" for n, x in zip(names, w)] + ["    ]"]
    if "--write" in sys.argv:
        open("../../Sources/Metrolist/Mix/AutoMixerWeights.swift", "w").write("\n".join(lines) + "\n}\n")
