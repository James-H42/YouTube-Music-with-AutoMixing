"""Checks the promises every plan of the new engine has to keep, without audio.

    python3 check_automixer_shape.py HOME PLANS.json
"""
import collections
import json
import sys

home, plans = sys.argv[1], json.load(open(sys.argv[2]))
songs = {}


def song(i):
    return songs.setdefault(i, json.load(open(f"{home}/Analysis/{i}.json")))


def value(points, x):
    for p, q in zip(points, points[1:]):
        if p["x"] <= x <= q["x"]:
            return q["y"] if q["x"] == p["x"] else p["y"] + (q["y"] - p["y"]) * (x - p["x"]) / (q["x"] - p["x"])
    return points[0]["y"] if x < points[0]["x"] else points[-1]["y"]


bad, count, deep = [], 0, collections.Counter()
for row in plans:
    a, b = song(row["a"]), song(row["b"])
    for k, p in enumerate(row["plans"]):
        count += 1
        say = lambda text: bad.append(f"{row['a']} > {row['b']} #{k}: {text}")
        length = p["beats"] * p["periodA"] if p["sync"] else p["seconds"]
        lengthB = p["beats"] * p["periodB"] if p["sync"] else p["seconds"]
        if p["outStart"] < 0 or p["outStart"] + length > a["duration"] + 0.1: say("leaves the old song's length")
        if p["inPoint"] < 0 or p["inPoint"] + lengthB > b["duration"]: say("leaves the new song's length")
        lanes = [("out." + n, p["outgoing"][n]) for n in ("volume", "bass", "mid", "high")] + [("in." + n, p["incoming"][n]) for n in ("volume", "bass", "mid", "high")]
        lanes += [("oldstem." + n, c) for n, c in (p.get("outgoingStems") or {}).items()] + [("newstem." + n, c) for n, c in (p.get("incomingStems") or {}).items()]
        for name, lane in lanes:
            xs = [q["x"] for q in lane["points"]]
            if xs != sorted(xs) or xs[0] < 0 or xs[-1] > 1.000001: say(f"{name} is out of order: {xs}")
            if any(not 0 <= q["y"] <= 1 for q in lane["points"]): say(f"{name} is outside 0...1")
        if value(p["outgoing"]["volume"]["points"], 1) > 1e-6: say("the old song is still heard at the end")
        if abs(value(p["incoming"]["volume"]["points"], 1) - 1) > 1e-6: say("the new song is not at full level at the end")
        if not p["sync"] and (p["outgoing"]["volume"]["points"][0]["y"] < 1 or value(p["incoming"]["volume"]["points"], 0) < 1): say("a drop does not start at full level")
        if p["sync"] or p.get("swap") is not None:
            if any(value(p["incoming"][n]["points"], 1) < 0.999 for n in ("bass", "mid", "high")): say("the new song's sound is not whole at the end")
            old, new = p.get("outgoingStems"), p.get("incomingStems")
            if old:
                if p["sync"] and any(value(old[n]["points"], 1) > 1e-6 for n in old): say("an old stem is still heard at the end")
                new = new or {n: {"points": [{"x": 0, "y": 1}, {"x": 1, "y": 1}]} for n in old}
                if any(value(new[n]["points"], 1) < 0.999 for n in new): say("a new stem is missing at the end")
                for lane in ("bass", "vocals"):
                    from_ = 0 if p["sync"] else p["swap"] + 0.005     # before a drop's swap the new song's pickup is heard
                    if any(value(old[lane]["points"], x / 200) + value(new[lane]["points"], x / 200) > 1.02 for x in range(201) if x / 200 >= from_): say(f"two {lane} parts at once")
            if p["sync"] and abs(p["periodB"] / p["periodA"] - 1) > 0.2001: say("tempo change over 20 %")
    if not row["plans"]:
        continue
    first = row["plans"][0]
    left = a["audibleEnd"] - first["outStart"]
    deep[(row["group"], left > 30 or first["inPoint"] > 20)] += 1
kinds = collections.Counter((r["group"], "none" if not r["plans"] else "blend" if r["plans"][0]["sync"] else "drop") for r in plans)
print(dict(kinds))
print(count, "plans,", len(bad), "broken promises")
print("\n".join(bad[:15]))
for g in dict.fromkeys(r["group"] for r in plans):
    print(f"{g:10} leaves over 30 s before the end, or enters after 20 s: {deep[(g, True)] / max(1, deep[(g, True)] + deep[(g, False)]):.0%}")
