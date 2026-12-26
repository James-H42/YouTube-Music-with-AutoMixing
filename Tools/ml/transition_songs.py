"""Finds which moment of each full song plays in the reference transition videos.

    .venv/bin/python transition_songs.py fetch            look up and download the songs of named_transitions.tsv
    .venv/bin/python transition_songs.py align [VIDEO]    line the songs up with the videos
    .venv/bin/python transition_songs.py report           what was found

`align` writes data/transitions/aligned.jsonl, one line per transition heard in a video:
where the first song is left, where the second is entered (seconds in the full recordings), the
speed each plays at, and how loud each song is in the low, middle and high range through the change.
"""
import json
import pathlib
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
import unicodedata
import urllib.parse

import numpy as np

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from transition_dataset import ROOT, decode as decode_command, raw_audio  # noqa: E402

LIST = HERE / "named_transitions.tsv"
SONGS = ROOT / "songs"
FOUND = ROOT / "songs.json"
OUT = ROOT / "aligned.jsonl"
LIBRARIES = HERE / "data/libraries"
AUDIO = {".webm", ".m4a", ".opus", ".mp3", ".flac"}

RATE = 12000
HOP = 600            # 50 ms
WINDOW = 5.0         # seconds compared at a time
STEP = 0.5
SPEEDS = np.round(np.arange(0.90, 1.1001, 0.01), 2)
LIKE = 0.42          # likeness a window needs: true songs score 0.6-0.97, wrong ones up to 0.37 (`null`)
SLIP = 0.2           # seconds two windows of one run may disagree


def decode(path, rate):
    done = subprocess.run(decode_command(path, rate), stdout=subprocess.PIPE, check=True)
    return np.frombuffer(done.stdout, np.float32)


def pairs():
    rows = []
    for line in LIST.read_text().splitlines():
        if line and not line.startswith("#"):
            rows.append(tuple(line.split("\t")))
    return rows


def plain(text):
    """Lower case without accents and signs; other scripts stay as they are."""
    text = "".join(c for c in unicodedata.normalize("NFKD", text.lower()) if not unicodedata.combining(c))
    return re.sub(r"[^\w ]|_", "", text)


def yt(*args):
    command = [str(HERE / ".venv/bin/yt-dlp"), "--js-runtimes", "node", "--no-warnings", *args]
    return subprocess.run(command, capture_output=True, text=True, stdin=subprocess.DEVNULL)


def song_file(song):
    places = [SONGS] + sorted(LIBRARIES.glob("*/Media"))
    for place in places:
        for path in place.glob(f"{song}.*"):
            if path.suffix in AUDIO and path.stat().st_size > 100_000:
                return path
    return None


def look_up(name):
    artist, title = name.split(" - ", 1)
    query = urllib.parse.quote(f"{artist} {title}")
    result = yt("--flat-playlist", "-I", "1:5", "--print", "%(id)s\t%(title)s",
                f"https://music.youtube.com/search?q={query}#songs")
    hits = [line.split("\t") for line in result.stdout.splitlines() if "\t" in line]
    words = set(plain(title).split())
    whole = plain(title).replace(" ", "")
    good = [hit for hit in hits
            if len(words & set(plain(hit[1]).split())) >= 0.6 * max(1, len(words)) or whole in plain(hit[1]).replace(" ", "")]
    if not good and not title.isascii():
        good = hits[:1]     # listed under its English name; lining up shows whether it is the song
    return [{"id": i, "title": t} for i, t in good[:3]]


def fetch():
    SONGS.mkdir(parents=True, exist_ok=True)
    found = json.loads(FOUND.read_text()) if FOUND.exists() else {}
    names = sorted({n for row in pairs() for n in row[1:3]})
    missing = [name for name in names if not found.get(name)]
    with ThreadPoolExecutor(4) as pool:          # four at a time is quick and still gentle on the site
        found.update(zip(missing, pool.map(look_up, missing)))
        FOUND.write_text(json.dumps(found, indent=1, ensure_ascii=False))

        def get(name):
            if not found[name]:
                return f"not found: {name}"
            song = found[name][0]["id"]
            if song_file(song) is None:
                result = yt("-q", "-f", "ba[abr<=140]/ba", "-o", str(SONGS / "%(id)s.%(ext)s"), "--", song)
                if song_file(song) is None:
                    return f"no audio: {name} {result.stderr.strip()[-160:]}"
        for message in filter(None, pool.map(get, names)):
            print(message)
    have = sum(1 for n in names if found.get(n) and song_file(found[n][0]["id"]))
    print(f"{have} of {len(names)} songs on disk")


# ---- lining up ---------------------------------------------------------------------------------

def bands(count=40, low=120, high=5000, size=2048):
    edges = np.geomspace(low, high, count + 1)
    bins = np.fft.rfftfreq(size, 1 / RATE)
    table = np.zeros((count, len(bins)), np.float32)
    for k in range(count):
        inside = (bins >= edges[k]) & (bins < edges[k + 1])
        if not inside.any():
            inside[np.argmin(abs(bins - np.sqrt(edges[k] * edges[k + 1])))] = True
        table[k, inside] = 1 / inside.sum()
    return table


BANDS = bands()


def spectrum(samples, hop, size=2048):
    padded = np.pad(samples, (size // 2, size))
    count = len(samples) // hop
    window = np.hanning(size).astype(np.float32)
    out = np.empty((count, size // 2 + 1), np.float32)
    for first in range(0, count, 4096):
        rows = np.arange(first, min(first + 4096, count))
        frames = padded[rows[:, None] * hop + np.arange(size)] * window
        out[rows] = np.abs(np.fft.rfft(frames, axis=1)) ** 2
    return out


def picture(samples, hop=HOP):
    """Log band levels with the slow part removed, so equalizing and fades matter little."""
    levels = np.log(spectrum(samples, hop) @ BANDS.T + 1e-7)
    width = int(1.5 * RATE / hop) | 1
    kernel = np.ones(width) / width
    slow = np.apply_along_axis(lambda x: np.convolve(np.pad(x, width // 2, "edge"), kernel, "valid"), 0, levels)
    return np.clip(levels - slow, -2, 3).astype(np.float32)


def at(features, times, hop=HOP):
    """Rows of `features` at fractional frame times; outside is zero."""
    where = np.asarray(times) * RATE / hop
    low = np.floor(where).astype(int)
    part = (where - low)[..., None].astype(np.float32)
    inside = (low >= 0) & (low + 1 < len(features))
    low = np.clip(low, 0, len(features) - 2)
    return ((1 - part) * features[low] + part * features[low + 1]) * inside[..., None]


def unit_rows(x):
    x = x.reshape(len(x), -1)
    return x / (np.linalg.norm(x, axis=1, keepdims=True) + 1e-6)


def windows(features, starts, speed):
    """Windows of the video as they would sound at the song's own speed."""
    count = int(WINDOW * RATE / HOP)
    inner = np.arange(count) * HOP / RATE / speed
    return unit_rows(at(features, starts[:, None] + inner[None, :]))


def runs(video, song):
    """Stretches of the video in which the song plays: (video start, end, song = speed * t + offset)."""
    count = int(WINDOW * RATE / HOP)
    if len(song) < count + 2:
        return []
    starts = np.arange(0, len(video) * HOP / RATE - WINDOW, STEP)
    places = np.arange(0, len(song) - count)
    rows = unit_rows(np.lib.stride_tricks.sliding_window_view(song, count, axis=0)[places].transpose(0, 2, 1))
    if len(starts) > 2400:
        # Long sets: look every 4 s first, then closely only around where the song was heard.
        coarse = starts[::int(4 / STEP)]
        top = np.max([(windows(video, coarse, speed) @ rows.T).max(1) for speed in SPEEDS], 0)
        near = np.zeros(len(starts), bool)
        for t in coarse[top >= LIKE]:
            near |= abs(starts - t) <= 25
        starts = starts[near]
        if len(starts) < 4:
            return []
    best = []
    for speed in SPEEDS:
        likeness = windows(video, starts, speed) @ rows.T
        place = likeness.argmax(1)
        best.append((likeness[np.arange(len(starts)), place], place * HOP / RATE))
    score = np.array([b[0] for b in best])
    place = np.array([b[1] for b in best])
    # A true run keeps speed and offset over many windows; look for the line, not for single windows.
    found = []
    for k, speed in enumerate(SPEEDS):
        offset = place[k] - speed * starts
        good = score[k] >= LIKE
        used = np.zeros(len(starts), bool)
        for i in np.where(good)[0]:
            if used[i]:
                continue
            members, last = [i], i
            for j in range(i + 1, len(starts)):
                if starts[j] - starts[last] > 6:
                    break
                if good[j] and not used[j] and abs(offset[j] - offset[last]) < SLIP:
                    members.append(j)
                    last = j
            if len(members) >= 4:
                used[members] = True
                found.append({"speed": float(speed), "offset": float(np.median(offset[members])),
                              "start": float(starts[members[0]]), "end": float(starts[members[-1]] + WINDOW),
                              "score": float(score[k][members].sum()), "mean": float(score[k][members].mean()),
                              "n": len(members)})
    found.sort(key=lambda r: -r["score"])
    kept = []
    for r in found:   # the same stretch is found at neighbouring speeds: keep the strongest
        if all(min(r["end"], q["end"]) - max(r["start"], q["start"]) < 0.5 * (r["end"] - r["start"]) for q in kept):
            kept.append(r)
    return sorted(kept, key=lambda r: r["start"])


def first_time(video, song, run):
    """Songs built on loops match in several places. When the start of the song fits a run nearly as
    well as the place found, the start is the likelier truth: players begin songs there."""
    if run["speed"] * run["start"] + run["offset"] < 45:
        return run
    starts = np.arange(run["start"], run["end"] - WINDOW + 0.01, STEP)
    count = int(WINDOW * RATE / HOP)
    early = song[: int(45 * RATE / HOP) + count]
    rows = unit_rows(np.lib.stride_tricks.sliding_window_view(early, count, axis=0).transpose(0, 2, 1))
    likeness = windows(video, starts, run["speed"]) @ rows.T
    lines = []
    for place in np.arange(0, 40, HOP / RATE):      # one line through all windows
        at_row = ((place + run["speed"] * (starts - starts[0])) * RATE / HOP).astype(int)
        inside = at_row < likeness.shape[1]
        lines.append((float(likeness[np.arange(len(starts))[inside], at_row[inside]].mean()), float(place)))
    mean, place = max(lines)
    if mean < 0.85 * run["mean"]:
        return run
    return dict(run, offset=place - run["speed"] * float(starts[0]), mean=mean)


def refine(video, song, run, hop=120):
    """Exact speed and offset from 10 ms pictures (`video` and `song` are samples)."""
    lo, hi = run["start"], run["end"]
    if hi - lo > 24:          # the part nearest the change is what matters; the caller passes it
        hi = lo + 24
    v = picture(video[int(lo * RATE):int(hi * RATE)], hop)
    inner = np.arange(len(v)) * hop / RATE
    middle = (lo + hi) / 2
    centre = run["speed"] * middle + run["offset"]
    first = max(0.0, centre - (hi - lo) * 0.6 - 1)
    s = picture(song[int(first * RATE):int((centre + (hi - lo) * 0.6 + 1) * RATE)], hop)
    flat = v / (np.linalg.norm(v) + 1e-6)

    def like(speed, shift):
        got = at(s, centre + shift + speed * (lo + inner - middle) - first, hop)
        return float((flat * got).sum() / (np.linalg.norm(got) + 1e-6))

    speed, shift = run["speed"], 0.0
    for ds, dt in ((0.0025, 0.03), (0.001, 0.01), (0.00025, 0.0025)):
        grid = [(like(speed + a * ds, shift + b * dt), speed + a * ds, shift + b * dt)
                for a in range(-5, 6) for b in range(-6, 7)]
        _, speed, shift = max(grid)
    return {"speed": round(speed, 5), "offset": centre + shift - speed * middle, "like": like(speed, shift)}


def follow(video, song, run, line, t0, t1, hop=120, span=3.0):
    """The song's position and speed at every second of t0...t1, followed outwards from the
    part of the run that was matched. Speeds change during a transition, so one line is not enough."""
    s, base = picture(song, hop), max(0.0, t0 - 3)
    v = picture(video[int(base * RATE):int((t1 + 3) * RATE)], hop)
    inner = np.arange(int(span * RATE / hop)) * hop / RATE - span / 2

    def best(t, guess, speeds, shifts):
        x = at(v, t - base + inner, hop)
        x = x / (np.linalg.norm(x) + 1e-6)
        top = (-1.0, guess, speeds[len(speeds) // 2])
        for speed in speeds:
            for shift in shifts:
                y = at(s, guess + shift + speed * inner, hop)
                top = max(top, (float((x * y).sum() / (np.linalg.norm(y) + 1e-6)), guess + shift, speed))
        return top

    middle = min(max((run["start"] + run["end"]) / 2, t0), t1)
    first = best(middle, line["speed"] * middle + line["offset"],
                 line["speed"] + np.arange(-0.05, 0.051, 0.01), np.arange(-0.2, 0.21, 0.02))
    out = [(middle, *first)]
    for way in (1, -1):
        t, (_, place, speed) = middle, first
        while t0 <= t + way <= t1:
            t += way
            like, p, q = best(t, place + way * speed, speed + np.arange(-0.03, 0.031, 0.01), np.arange(-0.08, 0.081, 0.02))
            place, speed = (p, q) if like > 0.3 else (place + way * speed, speed)
            out.append((t, like, place, speed))
    return sorted(out)      # (video time, likeness, song time, speed)


RANGES = {"low": (30, 200), "mid": (200, 2500), "high": (2500, 5800)}


def levels(video, first, second, pathA, pathB, lo, hi, hop=600, span=0.6):
    """How loud each song is in the video, per range and 50 ms, by least squares on the spectra."""
    times = np.arange(lo, hi, hop / RATE)
    v = spectrum(video[int(max(0, lo) * RATE):int((hi + 1) * RATE)], hop)[: len(times)]

    def song(samples, path):
        # Reads the song at the video's times. Speed changes are small, so spectra stay comparable.
        out = np.zeros((len(times), 1025), np.float32)
        known = [p[0] for p in path], [p[2] for p in path]
        place = np.interp(times, *known)
        place = np.where(times > known[0][-1], known[1][-1] + (times - known[0][-1]), place)
        place = np.where(times < known[0][0], known[1][0] + (times - known[0][0]), place)
        where = (place * RATE).astype(int)
        window = np.hanning(2048).astype(np.float32)
        padded = np.pad(samples, 1024)
        ok = (where >= 0) & (where + 2048 < len(padded))
        out[ok] = np.abs(np.fft.rfft(padded[where[ok][:, None] + np.arange(2048)] * window, axis=1)) ** 2
        return out

    count = min(len(v), len(times))
    v, sa, sb = np.sqrt(v[:count]), np.sqrt(song(first, pathA)[:count]), np.sqrt(song(second, pathB)[:count])
    bins = np.fft.rfftfreq(2048, 1 / RATE)
    half = int(span / 2 * RATE / hop)
    result = {"times": times[:count]}
    for name, (f0, f1) in RANGES.items():
        inside = (bins >= f0) & (bins < f1)
        x, p, q = v[:, inside], sa[:, inside], sb[:, inside]

        def total(z):
            c = np.concatenate([[0], np.cumsum(z.sum(1))])
            i = np.arange(count)
            return c[np.minimum(i + half + 1, count)] - c[np.maximum(i - half, 0)]
        pp, qq, pq, xp, xq = total(p * p), total(q * q), total(p * q), total(x * p), total(x * q)
        det = pp * qq - pq * pq
        ok = det > 1e-3 * pp * qq + 1e-9
        only_a, only_b = np.maximum(xp / (pp + 1e-9), 0), np.maximum(xq / (qq + 1e-9), 0)
        # Where one song has not begun or is over, the other alone explains the sound.
        ga = np.where(ok, (xp * qq - xq * pq) / np.where(ok, det, 1), np.where(pp > qq, only_a, 0))
        gb = np.where(ok, (xq * pp - xp * pq) / np.where(ok, det, 1), np.where(qq >= pp, only_b, 0))
        gb = np.where(ga < 0, only_b, gb)
        ga = np.where(gb < 0, only_a, ga)
        result["a_" + name], result["b_" + name] = np.maximum(ga, 0), np.maximum(gb, 0)
    return result


def line_up(video, rows):
    """Lines the songs of one video up with it."""
    found = json.loads(FOUND.read_text())
    done = []
    cache = {}

    def song(name):
        if name not in cache:
            hits = found.get(name) or []
            path = song_file(hits[0]["id"]) if hits else None
            if path is None:
                cache[name] = None
            else:
                samples = decode(path, RATE)
                cache[name] = (samples, picture(samples))
        return cache[name]

    samples = decode(raw_audio(video), RATE)
    view = picture(samples)
    heard = {}
    for name in {n for row in rows for n in row}:
        got = song(name)
        heard[name] = runs(view, got[1]) if got else None
    for a, b in rows:
        row = {"video": video, "from": a, "to": b}
        if heard[a] is None or heard[b] is None:
            row["problem"] = "no audio of " + (a if heard[a] is None else b)
        else:
            # The change: a run of A with a run of B that starts near A's end.
            choices = [(min(p["score"], 12) + min(q["score"], 12) - abs(q["start"] - p["end"]), p, q)
                       for p in heard[a] for q in heard[b]
                       if p["start"] < q["start"] and p["end"] < q["end"] and -25 < q["start"] - p["end"] < 8]
            if not choices:
                row["problem"] = "heard " + ", ".join(
                    f"{n}: " + ("nothing" if not heard[n] else " ".join(f"{r['start']:.0f}-{r['end']:.0f}" for r in heard[n]))
                    for n in (a, b))
            else:
                _, p, q = max(choices, key=lambda c: c[0])
                q = first_time(view, song(b)[1], q)
                p = dict(p, start=max(p["start"], p["end"] - 20))
                line_a = refine(samples, song(a)[0], p)
                line_b = refine(samples, song(b)[0], q)
                lo = max(0, min(p["end"], q["start"]) - 16)
                hi = min(len(samples) / RATE - 1, max(p["end"], q["start"]) + 16)
                path_a = follow(samples, song(a)[0], p, line_a, lo, hi)
                path_b = follow(samples, song(b)[0], q, line_b, lo, hi)
                curve = levels(samples, song(a)[0], song(b)[0], path_a, path_b, lo, hi)
                row.update(pathA=[[round(float(x), 3) for x in z] for z in path_a],
                           pathB=[[round(float(x), 3) for x in z] for z in path_b])
                row.update(runA=p, runB=q, a=line_a, b=line_b,
                           lengthA=round(len(song(a)[0]) / RATE, 2), lengthB=round(len(song(b)[0]) / RATE, 2),
                           curve={k: [round(float(x), 4) for x in z] for k, z in curve.items()})
        done.append(row)
        if "problem" in row:
            print(f"--  {video} {a} > {b}: {row['problem']}", flush=True)
        else:
            print(f"ok  {video} {a} > {b}: A ends {p['end']:.1f} B from {q['start']:.1f}  "
                  f"speeds {line_a['speed']:.3f} {line_b['speed']:.3f}  like {line_a['like']:.2f} {line_b['like']:.2f}", flush=True)
    return done


def align(only=None):
    done = []
    if OUT.exists() and only:
        done = [r for r in map(json.loads, OUT.read_text().splitlines()) if r["video"] not in only]
    wanted = {}
    for video, a, b in pairs():
        if only and video not in only:
            continue
        wanted.setdefault(video, []).append((a, b))
    # Long videos first, three at a time: each needs up to about 1 GB.
    order = sorted(wanted, key=lambda v: -raw_audio(v).stat().st_size)
    with ThreadPoolExecutor(3) as pool:
        for rows in pool.map(line_up, order, [wanted[v] for v in order]):
            done += rows
    OUT.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in done))
    print(sum("problem" not in r for r in done), "of", len(done), "lined up")


def measure():
    """The levels again, from the places already found (after a change to `levels`)."""
    found = json.loads(FOUND.read_text())
    rows = [json.loads(line) for line in OUT.read_text().splitlines()]

    def one(video):
        samples = decode(raw_audio(video), RATE)
        for r in rows:
            if r["video"] == video and "problem" not in r:
                a, b = (decode(song_file(found[r[k]][0]["id"]), RATE) for k in ("from", "to"))
                t = r["curve"]["times"]
                curve = levels(samples, a, b, r["pathA"], r["pathB"], t[0], t[-1] + 0.05)
                r["curve"] = {k: [round(float(x), 4) for x in z] for k, z in curve.items()}
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(one, sorted({r["video"] for r in rows})))
    OUT.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
    print("measured", sum("problem" not in r for r in rows))


def null():
    """Likeness of songs that are not in a video: the level LIKE has to be above."""
    found = json.loads(FOUND.read_text())
    video = picture(decode(raw_audio("SDe287V10w4"), RATE))
    for name in ["Yeat - Shmunk", "Kanye West - Hurricane", "Joji - Die For You", "Future - Real Sisters",
                 "The Lorax Singers - Let It Grow", "Shawn Mendes - Wonder"]:
        path = song_file(found[name][0]["id"])
        got = runs(video, picture(decode(path, RATE)))
        print(name, [(round(r["start"]), round(r["end"]), r["speed"], round(r["mean"], 2), r["n"]) for r in got][:8])


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else ""
    if what == "fetch":
        fetch()
    elif what == "align":
        align(set(sys.argv[2:]) or None)
    elif what == "measure":
        measure()
    elif what == "null":
        null()
    else:
        sys.exit(__doc__)
