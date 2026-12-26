"""Trains and tests transition_dataset.py on made-up videos whose transitions are known.

Songs from the app's test libraries are joined the way real videos join them: overlaps of 2 to 14 s
(half of them beat-matched), hard cuts, pauses, rewinds that replay an earlier transition, talking
before, after and over the music, and Shorts with only a few seconds of each song. The songs
are split three ways: song space, network, test.

  test_transition_dataset.py learn --speech DIR --songs 400         writes song_space.npz
  test_transition_dataset.py make  --speech DIR --seed N OUT        made-up videos to train on, as features
  test_transition_dataset.py train OUT                              writes change_net.npz
  test_transition_dataset.py test  --speech DIR [--kind reaction]   finds and measures; prints the score
  test_transition_dataset.py songs --speech DIR                     false finds inside single songs
  test_transition_dataset.py tracklist TqWShQvJBmU                  a real DJ set against its published tracklist
  test_transition_dataset.py stems --reels 8                        stem hand-overs at known times (.venv-stems)

DIR holds spoken sentences in any audio format. To make some with macOS voices, outside the agent sandbox:
  say -v Samantha -o DIR/1.aiff "Oh my god, chat, did you hear that?"
"""
import argparse
import hashlib
import json
import pathlib
import random
import subprocess
import tempfile

import numpy as np
import soundfile as sf

import transition_dataset as td

RATE = 32_000
EDITS = ("cut", "pause")


def load(path, start=None, length=None):
    run = subprocess.run(td.decode(path, RATE, 1, start, length), capture_output=True, check=True)
    return np.frombuffer(run.stdout, np.float32).copy()


class Library:
    def __init__(self, homes, part):
        self.songs = {}
        for home in map(pathlib.Path, homes):
            for path in sorted((home / "Media").glob("*.webm")):
                analysis = home / "Analysis" / f"{path.stem}.json"
                fifth = int(hashlib.sha1(path.stem.encode()).hexdigest(), 16) % 5
                if analysis.exists() and path.stem not in self.songs and fifth in part:
                    self.songs[path.stem] = (path, analysis)
        self.ids = sorted(self.songs)

    def beats(self, song):
        data = json.loads(self.songs[song][1].read_text())
        return data["bpm"], np.array(data["beats"]), data["beatConfidence"], data["duration"]


def blend(library, rng, short):
    """One transition: (samples, overlap start, overlap end, beat-matched)."""
    while True:
        a, b = rng.sample(library.ids, 2)
        bpm_a, beats_a, sure_a, long_a = library.beats(a)
        bpm_b, beats_b, sure_b, long_b = library.beats(b)
        if min(long_a, long_b) < 120:
            continue
        overlap = rng.uniform(1.2, 6) if short else rng.uniform(3, 14)
        before, after = (rng.uniform(2.5, 11) if short else rng.uniform(12, 45) for _ in range(2))
        out, into = rng.uniform(before + 5, long_a - overlap - 15), rng.uniform(10, long_b - overlap - after - 5)
        tempo, matched = 1.0, False
        if min(sure_a, sure_b) > 0.6 and bpm_a > 0 and bpm_b > 0 and abs(bpm_a / bpm_b - 1) < 0.08 and len(beats_a) and len(beats_b):
            out, into = beats_a[np.abs(beats_a - out).argmin()], beats_b[np.abs(beats_b - into).argmin()]
            tempo, matched = bpm_a / bpm_b, True
        elif rng.random() < 0.6:
            continue  # beat-matched pairs are rare in a random draw: skip most others
        break
    x = load(library.songs[a][0], out - before, before + overlap)
    y = load(library.songs[b][0], into, (overlap + after) * tempo)
    if matched:
        y = np.frombuffer(subprocess.run(["ffmpeg", "-v", "error", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-", "-af",
                                          f"atempo={tempo}", "-f", "f32le", "-"], input=y.tobytes(), capture_output=True, check=True).stdout, np.float32).copy()
    x, y = (s * 0.12 / (np.sqrt((s ** 2).mean()) + 1e-6) for s in (x, y))
    n = int(overlap * RATE)
    ramp = np.linspace(0, 1, n)
    total = np.zeros(max(len(x), len(x) - n + len(y)), np.float32)
    shape = rng.random()
    if shape < 0.35:                    # the bass changes hands halfway, the rest fades
        (low_x, high_x), (low_y, high_y) = split_bass(x[-n:]), split_bass(y[:n])
        swap = np.clip((ramp - 0.5) * overlap / 0.1 + 0.5, 0, 1)
        x[-n:] = low_x * (1 - swap) + high_x * np.cos(ramp * np.pi / 2)
        y[:n] = low_y * swap + high_y * np.sin(ramp * np.pi / 2)
    elif shape < 0.6:                   # both at full level in the middle
        x[-n:] *= np.clip((1 - ramp) * 3, 0, 1)
        y[:n] *= np.clip(ramp * 3, 0, 1)
    else:
        x[-n:] *= np.cos(ramp * np.pi / 2)
        y[:n] *= np.sin(ramp * np.pi / 2)
    total[: len(x)] += x
    total[len(x) - n: len(x) - n + len(y)] += y
    return total, (len(x) - n) / RATE, len(x) / RATE, matched


def split_bass(x):
    spectrum = np.fft.rfft(x)
    low = np.fft.irfft(spectrum * (np.fft.rfftfreq(len(x), 1 / RATE) < 200), len(x)).astype(np.float32)
    return low, x - low


class Reel:
    def __init__(self):
        self.parts, self.length, self.truth = [], 0, []

    def add(self, samples, *transitions):
        for start, end, kind in transitions:
            at = self.length / RATE
            self.truth.append({"start": at + start, "end": at + end, "kind": kind})
        self.parts.append(samples.astype(np.float32))
        self.length += len(samples)


def make_reel(library, speech, rng, kind, seconds):
    reel, room = Reel(), lambda s: (np.random.default_rng(rng.random().__hash__()).normal(0, 0.0015, int(s * RATE))).astype(np.float32)
    def talk(over=None):
        voice = rng.choice(speech) * 1.3
        if over is None:
            return np.concatenate([room(0.4), voice, room(rng.uniform(0.3, 2))])
        at = rng.randrange(max(1, len(over) - len(voice)))
        part = over[at: at + len(voice)]
        part *= 0.5  # the streamer turns the music down
        part += voice[: len(part)]
        return over
    while reel.length / RATE < seconds:
        music, start, end, matched = blend(library, rng, kind == "short")
        label = "matched" if matched else "plain"
        if kind != "reaction":
            join = rng.random()
            reel.add(music, (start, end, label))
            if join < 0.3:
                reel.truth.append({"start": reel.length / RATE, "end": reel.length / RATE, "kind": "pause"})
                reel.add(np.zeros(int(rng.uniform(0.3, 1) * RATE), np.float32))
            else:
                reel.truth.append({"start": reel.length / RATE, "end": reel.length / RATE, "kind": "cut"})
            continue
        reel.add(talk())
        if rng.random() < 0.5:                                      # talks over the first song only
            limit = int(start * RATE)
            music[:limit] = talk(music[:limit].copy())
        covered = rng.random() < 0.2
        if covered:                                                 # talks right over the overlap
            voice, at = rng.choice(speech) * 1.3, int(max(0, start - 1) * RATE)
            part = music[at: at + len(voice)]
            part *= 0.5
            part += voice[: len(part)]
        event, label = rng.random(), "talked" if covered else label
        if event < 0.25 and start > 14:                             # pauses in song A, then goes on
            at = int(rng.uniform(5, start - 8) * RATE)
            reel.add(music[:at])
            reel.add(talk())
            reel.add(music[at:], (start - at / RATE, end - at / RATE, label))
        elif event < 0.5 and end + 8 < len(music) / RATE:           # rewinds and plays it again
            stop, back = int((end + 6) * RATE), int(max(0, start - rng.uniform(5, 15)) * RATE)
            reel.add(music[:stop], (start, end, label))
            reel.truth.append({"start": reel.length / RATE, "end": reel.length / RATE, "kind": "cut"})
            reel.add(music[back:], (start - back / RATE, end - back / RATE, "replay"))
        elif event < 0.7 and start > 25:                            # skips ahead in the same song
            at, jump = int(rng.uniform(6, 10) * RATE), int(rng.uniform(4, 8) * RATE)
            music = np.concatenate([music[:at], music[at + jump:]])
            reel.add(music, (start - jump / RATE, end - jump / RATE, label))
        else:
            reel.add(music, (start, end, label))
    return np.concatenate(reel.parts), reel.truth


def features_of(samples, scanner):
    with tempfile.TemporaryDirectory() as folder:
        path = pathlib.Path(folder) / "reel.wav"
        sf.write(path, np.clip(samples, -1, 1), RATE)
        return td.scan(path, scanner)


def learn(args, library, speech, scanner):
    """Song space: linear discriminants between songs, whitened by how much one song varies.

    Each song gives four 15 s excerpts, two of them with someone talking, so that neither a new
    section nor the streamer's voice looks like a new song."""
    rng, groups = random.Random(args.seed), []
    for song in rng.sample(library.ids, min(args.songs, len(library.ids))):
        length = library.beats(song)[3]
        if length < 100:
            continue
        parts = []
        for number in range(4):
            part = load(library.songs[song][0], length * (0.1 + 0.2 * number) + rng.uniform(0, 5), 15)
            part *= 0.12 / (np.sqrt((part ** 2).mean()) + 1e-6)
            if number % 2:
                voice = rng.choice(speech)[: len(part)]
                part[: len(voice)] = part[: len(voice)] * 0.5 + voice * 1.3
            parts.append(np.resize(part, 47 * td.STEP))
        x = td.sound(scanner(np.concatenate(parts)))
        groups.append(np.array([x[k: k + 6].mean(0) for k in range(0, len(x) - 6, 6)]))   # 2 s averages
    means = np.array([g.mean(0) for g in groups])
    within = sum((g - m).T @ (g - m) for g, m in zip(groups, means)) / sum(len(g) for g in groups)
    within += np.eye(len(within)) * np.trace(within) / len(within) * 0.1
    values, vectors = np.linalg.eigh(within)
    white = vectors / np.sqrt(values)
    centred = (means - means.mean(0)) @ white
    spread, turn = np.linalg.eigh(centred.T @ centred / len(centred))
    axes = white @ turn[:, ::-1][:, :48]
    np.savez_compressed(td.SONG_SPACE, mean=means.mean(0).astype(np.float32), axes=axes.astype(np.float32))
    print(f"{len(groups)} songs; the 48 axes hold {spread[::-1][:48].sum() / spread.sum():.0%} of what separates songs")


def make(args, library, speech, scanner):
    out, rng = pathlib.Path(args.out), random.Random(args.seed)
    out.mkdir(parents=True, exist_ok=True)
    for number in range(args.reels):
        samples, truth = make_reel(library, speech, rng, args.kind or ("examples", "short", "reaction")[number % 3], args.seconds)
        features = features_of(samples, scanner)
        np.savez(out / f"reel-{args.seed}-{number}.npz", truth=np.array([(t["start"], t["end"]) for t in truth]),
                 **{k: v.astype(np.float16) for k, v in features.items()})
    for song in rng.sample(library.ids, args.songs):             # whole songs: nothing changes
        features = features_of(load(library.songs[song][0], 0, 200), scanner)
        np.savez(out / f"song-{args.seed}-{song}.npz", truth=np.zeros((0, 2)), **{k: v.astype(np.float16) for k, v in features.items()})


def train(args):
    import torch
    torch.manual_seed(0)
    rng, net, sets = np.random.default_rng(0), td.ChangeNet(weights=None), []
    for path in sorted(pathlib.Path(args.out).glob("*.npz")):
        data = {k: v.astype(np.float32) for k, v in np.load(path).items()}
        truth, at = data.pop("truth"), np.arange(len(data["music"])) * td.FRAME
        target = np.zeros((len(at), 5), np.float32)                   # change, blend, start, end, near
        if len(truth):
            middle = truth.mean(1)
            nearest = np.abs(at[:, None] - middle).argmin(1)
            away = np.abs(at - middle[nearest])
            start, end = truth[nearest, 0], truth[nearest, 1]
            target = np.stack([np.exp(-0.5 * (away / 0.7) ** 2), end - start > 1, start - at, end - at, away < 1.5], 1).astype(np.float32)
        sets.append((net.tables(td.change_inputs(data)), target))
    spots = np.array([(n, i) for n, (_, target) in enumerate(sets) for i in range(len(target))])
    near = np.array([sets[n][1][i, 0] > 0.05 for n, i in spots])
    print(f"{len(sets)} files, {len(spots) * td.FRAME / 60:.0f} min, {near.sum()} frames near a change")
    optimiser = torch.optim.AdamW(net.net.parameters(), 2e-3, weight_decay=0.02)
    epochs, per = args.epochs, 2 * int(near.sum())
    batch = 32                                                         # files per step x 16 spots of each
    schedule = torch.optim.lr_scheduler.OneCycleLR(optimiser, 4e-3, total_steps=epochs * (per // 512 + 1))
    by_file = [(np.flatnonzero(t[:, 0] > 0.05), np.flatnonzero(t[:, 0] <= 0.05)) for _, t in sets]
    share = np.array([len(b[0]) + 40 for b in by_file], float)   # whole songs, without hits, count too
    net.net.train()
    for epoch in range(epochs):
        total = 0.0
        for _ in range(per // 512 + 1):
            images, lines, targets = [], [], []
            for n in rng.choice(len(sets), batch, p=share / share.sum()):
                hits, others = by_file[n]
                pick = np.concatenate([rng.choice(hits, 6) if len(hits) else [], rng.choice(others, 10 if len(hits) else 16)]).astype(int)
                i, l = net.pictures(sets[n][0], pick)
                images.append(i), lines.append(l), targets.append(sets[n][1][pick])
            images = [torch.cat(x) for x in zip(*images)]
            lines = [torch.cat(x) for x in zip(*lines)]
            target = torch.from_numpy(np.concatenate(targets)).to(net.device)
            if rng.random() < 0.5:                                    # time backwards is as good a mix
                images, lines = [x.flip(2, 3) for x in images], [x.flip(2) for x in lines]
                target = torch.stack([target[:, 0], target[:, 1], -target[:, 3], -target[:, 2], target[:, 4]], 1)
            out, near_by = net.net(images, lines), target[:, 4]
            bce = torch.nn.functional.binary_cross_entropy_with_logits
            loss = bce(out[:, 0], target[:, 0]) + 0.3 * (bce(out[:, 1], target[:, 1], reduction="none") * near_by).sum() / near_by.sum().clamp(min=1)
            loss = loss + 0.05 * (torch.nn.functional.smooth_l1_loss(out[:, 2:4], target[:, 2:4], reduction="none").sum(1) * near_by).sum() / near_by.sum().clamp(min=1)
            optimiser.zero_grad()
            loss.backward()
            optimiser.step()
            schedule.step()
            total += float(loss.detach())
        print(f"  round {epoch + 1}: loss {total / (per // 512 + 1):.3f}", flush=True)
    net.store(td.CHANGE_NET)


def test(args, library, speech, scanner):
    from beat_this.inference import Audio2Beats
    tracker = Audio2Beats(checkpoint_path="final0", device=td.device(), dbn=False)
    net = td.ChangeNet()
    rng, results, false, blends, prints = random.Random(args.seed + 1000), [], 0, 0, []
    minutes = 0
    with tempfile.TemporaryDirectory() as folder:
        path = pathlib.Path(folder) / "reel.wav"
        for number in range(args.reels):
            kind = args.kind or ("examples", "short", "reaction")[number % 3]
            samples, truth = make_reel(library, speech, rng, kind, args.seconds)
            minutes += len(samples) / RATE / 60
            sf.write(path, np.clip(samples, -1, 1), RATE)
            features = td.scan(path, scanner)
            clips = [td.measure(path, f"reel{number}", features, c, tracker) for c in td.find_changes(features, net)]
            taken = set()
            for t in truth:
                near = [(abs(c["videoStart"] + sum(c["overlap"]) / 2 - (t["start"] + t["end"]) / 2), n) for n, c in enumerate(clips) if n not in taken]
                distance, n = min(near, default=(1e9, None))
                clip = clips[n] if distance < 3 + (t["end"] - t["start"]) / 2 else None
                if clip:
                    taken.add(n)
                    if t["kind"] not in EDITS and clip["use"] != "reject":
                        prints.append((t["kind"], td.print_of(features, clip["videoStart"] + sum(clip["overlap"]) / 2)))
                results.append((kind, t, clip))
                if args.verbose:
                    print(kind, t["kind"], f"{t['start']:.1f}-{t['end']:.1f}", clip and (clip["use"], clip["why"], clip["chance"], [round(clip["videoStart"] + o, 1) for o in clip["overlap"]], clip["beatHold"], clip["talkedOver"]))
            for n, clip in enumerate(clips):
                if n not in taken:
                    false += clip["use"] != "reject"
                    blends += clip["use"] == "train"
                    if args.verbose:
                        print(kind, "FALSE", round(clip["videoStart"] + clip["overlap"][0], 1), clip["use"], clip["why"], clip["chance"])
    print(f"{args.reels} reels, {minutes:.0f} min")
    print("made         count  found   train  review  reject")
    groups = [(f"{k} overlap", lambda r, k=k: r[0] == k and r[1]["kind"] not in EDITS) for k in ("examples", "short", "reaction")]
    groups += [("  matched", lambda r: r[1]["kind"] == "matched"), ("  plain", lambda r: r[1]["kind"] == "plain"),
               ("  talked over", lambda r: r[1]["kind"] == "talked"), ("  replay", lambda r: r[1]["kind"] == "replay"), ("cut", lambda r: r[1]["kind"] == "cut"), ("pause", lambda r: r[1]["kind"] == "pause")]
    for name, choose in groups:
        rows = [r for r in results if choose(r)]
        use = [r[2]["use"] if r[2] else None for r in rows]
        print(f"{name:17} {len(rows):4}  {sum(u is not None for u in use):4}   " + "    ".join(f"{use.count(u):4}" for u in ("train", "review", "reject")))
    for name, rows in (("overlaps", [c for _, t, c in results if c and t["kind"] not in EDITS]), ("cuts", [c for _, t, c in results if c and t["kind"] == "cut"])):
        if rows:
            print(f"{name}: chance {np.percentile([c['chance'] for c in rows], [5, 25, 50, 75]).round(2)}, blend {np.percentile([c['blend'] for c in rows], [5, 25, 50, 75, 95]).round(2)}")
    print(f"false finds: {false} kept, of which {blends} as train")
    found = [(t, c) for _, t, c in results if c and t["kind"] not in EDITS and c["blend"] >= 0.5]
    for index, name in enumerate(("start", "end")):
        error = np.array([c["videoStart"] + c["overlap"][index] - t[name] for t, c in found])
        print(f"overlap {name}: off by {np.median(error):+.2f} s in the middle, {np.median(abs(error)):.2f} s typical, 90 % within {np.percentile(abs(error), 90):.1f} s")
    hold = {k: [c["beatHold"] for t, c in found if t["kind"] == k and c["beatHold"] is not None] for k in ("matched", "plain")}
    print("beat holds (middle value): " + ", ".join(f"{k} {np.median(v):.2f} (n={len(v)})" for k, v in hold.items() if v))
    best = lambda a, b: max(float((a[max(0, l): len(a) + min(0, l)] * b[max(0, -l): len(b) + min(0, -l)]).sum(1).mean()) for l in range(-13, 14))
    same, other = [], []
    for n, (kind, a) in enumerate(prints):
        for m in range(n):
            (same if kind == "replay" and m == n - 1 else other).append(best(a, prints[m][1]))
    if same and other:
        print(f"copies: likeness {np.percentile(same, [0, 10, 50]).round(3)} (lowest, 10 %, middle); different transitions at most {max(other):.3f}, 99.9 % under {np.percentile(other, 99.9):.3f}")


def songs(args, library, speech, scanner):
    chosen = random.Random(args.seed + 2000).sample(library.ids, args.songs)
    count, wrong, net = 0, [], td.ChangeNet()
    for song in chosen:
        features = td.scan(library.songs[song][0], scanner)
        count += len(features["music"]) * td.FRAME / 60
        wrong += [(song, round(i * td.FRAME), round(chance, 2)) for i, chance, blend, *_ in td.find_changes(features, net) if blend >= 0.5]
        if td.talk(features).mean() > 0.1:
            print(f"  {song}: heard as talking {td.talk(features).mean():.0%}")
    print(f"{len(chosen)} whole songs, {count:.0f} min: {len(wrong)} false blends, {sum(w[2] >= td.CHANGE_SURE for w in wrong)} of them sure; chances", sorted(w[2] for w in wrong))


def tracklist(args):
    """A real DJ set whose track lengths are published: is a change found where each track ends?

    The lengths are rounded and the upload may start late or run fast, so a start offset and a speed
    are fitted first. The same fit on evenly spread times shows how much agreement is luck."""
    path = td.raw_audio(args.out)
    lengths = [td.seconds(line.rstrip("\n").split("\t")[7]) for line in open(args.tracks, encoding="utf-8")
               if not line.startswith("#") and args.album in line.split("\t")[1]]
    ends = np.cumsum(lengths)[:-1]
    features = td.scan(path, td.Scanner())
    long = len(features["music"]) * td.FRAME
    changes = td.find_changes(features, td.ChangeNet())
    found = np.array([(c[3] + c[4]) / 2 for c in changes])
    def agreement(times):
        best = (0, 0.0, 1.0)
        for speed in np.arange(0.98, 1.0201, 0.0025):
            for offset in np.arange(-20, 20.1, 1):
                hits = int((np.abs(found[:, None] - (times * speed + offset)).min(0) < 8).sum())
                best = max(best, (hits, -abs(offset), speed))
        return best
    hits, offset, speed = agreement(ends)
    rng = np.random.default_rng(0)
    luck = [agreement(np.sort(rng.uniform(30, long - 30, len(ends))))[0] for _ in range(100)]
    print(f"{path.name}: {long / 60:.1f} min, tracklist {sum(lengths) / 60:.1f} min; {len(ends)} track changes, {len(found)} found")
    print(f"track ends with a change found within 8 s: {hits} of {len(ends)} (offset {-offset:.0f} s, speed {speed:.4f}); random times: {np.mean(luck):.1f}, at most {max(luck)}")
    print("found at", " ".join(f"{int(t // 60)}:{int(t % 60):02d}" for t in found))
    print("listed  ", " ".join(f"{int(t // 60)}:{int(t % 60):02d}" for t in ends))


def stems(args, library):
    """Songs whose stems change hands at times chosen here, mixed, separated again and labelled."""
    import torch
    from demucs.apply import apply_model
    from demucs.pretrained import get_model
    model, rng, errors = get_model("htdemucs").eval(), random.Random(args.seed), {}
    def split(wav):
        with torch.no_grad():
            return apply_model(model, wav[None], device=td.device(), split=True, overlap=0.25)[0].cpu().numpy()
    for _ in range(args.reels):
        pair = []
        for song in rng.sample(library.ids, 2):
            run = subprocess.run(td.decode(library.songs[song][0], 44_100, 2, 60, 40), capture_output=True, check=True)
            wav = np.frombuffer(run.stdout, np.float32).reshape(-1, 2).T.copy()
            pair.append(split(torch.from_numpy(wav * 0.12 / (wav.std() + 1e-6))))
        n = min(x.shape[2] for x in pair)
        times, mix = np.arange(n) / 44_100, 0
        swaps = {name: rng.uniform(16, 24) for name in td.STEMS}
        for k, name in enumerate(model.sources):
            gain = np.clip((times - swaps[name]) / 0.2 + 0.5, 0, 1).astype(np.float32)
            mix = mix + pair[0][k][:, :n] * (1 - gain) + pair[1][k][:, :n] * gain
        again = split(torch.from_numpy(mix))
        for k, name in enumerate(model.sources):
            label = td.stem_label(again[k].mean(0)[::2].copy(), 15.0, 25.0, name)
            if label["swap"]:
                errors.setdefault(name, []).append((abs(label["swap"] - swaps[name]), label["clear"]))
    for name, found in [*errors.items(), ("all", sum(errors.values(), []))]:
        clear = [e for e, sure in found if sure >= 0.75]
        print(f"{name:7} {len(found)} of {args.reels * (4 if name == 'all' else 1)}: off by {np.median([e for e, _ in found]):.2f} s typical, "
              f"{sum(e < 0.5 for e, _ in found)} within 0.5 s; of the {len(clear)} clear ones {sum(e < 0.5 for e in clear)}")


def main():
    here = pathlib.Path(__file__).resolve().parent / "data" / "libraries"
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("mode", choices=("learn", "make", "train", "test", "songs", "tracklist", "stems"))
    parser.add_argument("out", nargs="?", help="folder of made-up videos (make, train), or a video id (tracklist)")
    parser.add_argument("--tracks", default=str(here.parents[1] / ".." / "groundtruth" / "mix-albums.tsv"))
    parser.add_argument("--album", default="Soul Mix Show")
    parser.add_argument("--epochs", type=int, default=8)
    parser.add_argument("--homes", nargs="+", default=[str(here / "mg-audit-after"), str(here / "refhome-a"), str(here / "refhome-c")])
    parser.add_argument("--speech")
    parser.add_argument("--reels", type=int, default=9)
    parser.add_argument("--seconds", type=float, default=300)
    parser.add_argument("--songs", type=int, default=15)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--kind", choices=("examples", "short", "reaction"))
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()
    if args.mode == "train":
        return train(args)
    if args.mode == "tracklist":
        return tracklist(args)
    if args.mode == "stems":
        return stems(args, Library(args.homes, (4,)))
    speech = [load(p) for p in sorted(pathlib.Path(args.speech).iterdir())]
    speech = [s * 0.12 / (np.sqrt((s ** 2).mean()) + 1e-6) for s in speech]
    library = Library(args.homes, {"learn": (0, 1), "make": (2, 3)}.get(args.mode, (4,)))
    print(f"{len(library.ids)} songs to draw from")
    {"learn": learn, "make": make, "test": test, "songs": songs}[args.mode](args, library, speech, td.Scanner())


if __name__ == "__main__":
    main()
