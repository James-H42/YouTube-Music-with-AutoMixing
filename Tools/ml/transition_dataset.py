"""Builds a data set of song transitions (Spotify Mix, Apple Music AutoMix) from YouTube videos.

Takes a list of videos, downloads their audio with yt-dlp, finds the moments where one song is
mixed into another, cuts each one out with context on both sides, and writes one line of labels
per clip. Works on compilations of examples and on livestream recordings, where talking, pauses,
rewinds and skips sit between the examples.

  transition_dataset.py run LIST.txt          download, scan and cut everything in the list
  transition_dataset.py download LIST.txt     only download
  transition_dataset.py segment [VIDEO_ID …]  scan and cut what is downloaded (--rescan: again)
  transition_dataset.py stems                 label how each stem changes hands (run it with .venv-stems)
  transition_dataset.py status                what the data set holds

LIST.txt has one video or playlist per line. After the address, optional words say what is known:

  https://youtu.be/XXXXXXXXXXX  kind=examples  service=spotify
  https://youtu.be/YYYYYYYYYYY  kind=reaction  service=apple  from=12:30  to=1:45:00
  # kind: examples | reaction (guessed when left out);  service: spotify | apple | mixed | dj
  # from/to: only look at this part of the video

How a transition is found:
1. PANNs' Cnn14 tagger marks music and speech every 0.32 s. Stretches without music are dropped.
2. A small network looks at pictures of how alike the moments around each frame are (in "song
   space", the directions in which songs differ from each other but not from themselves, and in
   timbre, spectrum and harmony), 8 s and 31 s either side. A new song shows as two blocks that
   don't resemble each other. It was trained on made-up videos by test_transition_dataset.py.
3. The network also says when the second song starts to be heard, when the first is gone, and
   whether they overlap at all. No overlap means a cut (a skip, a rewind or a video edit), and
   silence means a pause: neither is a mix.
4. Beat This! follows the beats through the overlap, for tempo and whether the beat holds.

Output, all in the git-ignored data/transitions/:
  raw/ID.*          audio as downloaded, with ID.info.json
  work/ID.npz       features of the whole video, so cutting again is quick
  clips/*.flac      44.1 kHz stereo, up to 30 s before and after each overlap
  clips.jsonl       labels, one line per clip; times are seconds from the start of the clip
  stems/*.json      per clip and stem: "swap", when it passes from the first song to the second
                    ("clear" 0 to 1 says how plainly; the check in Tools/ml/README.md),
                    "leaves" and "enters" around a silence, and the level every 0.1 s
  verdicts.tsv      optional, by hand: clip<TAB>train|review|reject<TAB>note. Overrides "use"

"use" in clips.jsonl: "train" (a clear blend), "review" (listen first: talked over, unsure, or a cut
that keeps the beat), "reject" (cut or pause; no audio is written). "group" joins copies of one
transition (replays, reposts); "best" marks the cleanest copy. "split" never divides a video or a group.

Run with .venv/bin/python; needs ffmpeg and yt-dlp. The GPU is not available in the agent sandbox,
where this runs on the CPU, more slowly.
"""
import argparse
import collections
import hashlib
import inspect
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time

import numpy as np

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE / "data" / "transitions"
PANNS = HERE / "data" / "models-panns" / "cnn14-dlm.pth"
SONG_SPACE = HERE / "song_space.npz"   # made by `test_transition_dataset.py learn`
CHANGE_NET = HERE / "change_net.npz"   # made by `test_transition_dataset.py train`
PANNS_URL = "https://zenodo.org/records/3987831/files/Cnn14_DecisionLevelMax_mAP%3D0.385.pth?download=1"
PANNS_MD5 = "70539c43c18b6a289b3199c503a82c5a"

RATE = 32_000                # what Cnn14 was trained on
STEP = 10_240                # samples per coarse frame (Cnn14 shrinks time by 32 x 320)
FRAME = STEP / RATE          # 0.32 s
FINE_RATE = 22_050
FINE_HOP = 0.1
CONTEXT = 30.0               # seconds kept on each side of an overlap
MIN_SIDE = 2.0               # less than this of either song is not enough to tell them apart
GOOD_SIDE = 4.0              # less than this and a person should listen
AUDIO = (".webm", ".m4a", ".opus", ".mp3", ".ogg", ".mp4", ".mka", ".mkv", ".flac", ".wav")

CHANGE_PEAK = 0.15           # moments below this are not looked at
CHANGE_KEEP = 0.35           # a chance below this is not a change of song
CHANGE_SURE = 0.85           # below this a person should listen
SPEECH_MAX = 0.3             # share of the overlap that may be talked over in a "train" clip
CUT_MAX = 1.0                # seconds; the overlap of a hard cut measures up to about this


# ---------------------------------------------------------------- list and download

def seconds(text):
    total = 0.0
    for part in str(text).split(":"):
        total = total * 60 + float(part)
    return total


def parse_list(path):
    entries = []
    for number, line in enumerate(open(path, encoding="utf-8"), 1):
        line = re.sub(r"(^|\s)#.*", "", line).strip()
        if not line:
            continue
        url, *words = line.split()
        if re.fullmatch(r"[\w-]{11}", url):
            url = f"https://www.youtube.com/watch?v={url}"
        if not url.startswith("http"):
            sys.exit(f"{path}:{number}: not an address: {url}")
        options = {}
        for word in words:
            key, _, value = word.partition("=")
            allowed = {"kind": ("examples", "reaction"), "service": ("spotify", "apple", "mixed", "dj")}
            if key in ("from", "to") and re.fullmatch(r"[\d:.]+", value):
                options[key] = seconds(value)
            elif key in allowed and value in allowed[key]:
                options[key] = value
            else:
                sys.exit(f"{path}:{number}: don't understand {word!r}")
        entries.append((url, options))
    return entries


UPDATE = ".venv/bin/python -m pip install -U 'yt-dlp[default]'"


def yt_dlp(args):
    beside = pathlib.Path(sys.executable).parent / "yt-dlp"   # the one in .venv, else the system's
    program = str(beside) if beside.exists() else shutil.which("yt-dlp")
    if not program:
        sys.exit(f"yt-dlp is not installed: {UPDATE}")
    command = [program, "--no-update"]
    if not shutil.which("deno") and shutil.which("node"):
        command += ["--js-runtimes", "node"]  # YouTube needs a JavaScript runtime; deno is the default
    if args.cookies_from_browser:
        command += ["--cookies-from-browser", args.cookies_from_browser]
    return command


def raw_audio(video):
    return next((p for p in sorted((ROOT / "raw").glob(f"{video}.*")) if p.suffix in AUDIO), None)


def load_sources():
    path = ROOT / "sources.json"
    return json.loads(path.read_text()) if path.exists() else {}


def write_json(path, data):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(data, indent=1, ensure_ascii=False))
    temporary.replace(path)


def download(args):
    """Downloads every listed video once. Returns the ids in the list and the number of failures."""
    raw = ROOT / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    sources = load_sources()
    ids, failures = [], []
    wanted = f"bv*[height<={args.video}]+ba/b[height<={args.video}]" if args.video else "ba/b"
    for url, options in parse_list(args.list):
        # A watch link that also names a playlist means that one video; a playlist link means all.
        listing = subprocess.run(yt_dlp(args) + ["--flat-playlist", "--no-playlist", "--print", "%(id)s", url],
                                 capture_output=True, text=True)
        found = [i for i in listing.stdout.split() if i != "NA"]
        if not found:
            reason = (listing.stderr.strip().splitlines() or ["no video found"])[-1]
            failures.append(f"{url}: {reason}")
            continue
        for video in found:
            if video in ids:
                continue
            sources[video] = {"url": f"https://www.youtube.com/watch?v={video}", **options}
            write_json(ROOT / "sources.json", sources)
            if raw_audio(video):
                ids.append(video)
                print(f"{video}: already downloaded", flush=True)
                continue
            free = shutil.disk_usage(ROOT).free / 1e9
            if free < args.min_free_gb:
                failures.append(f"{video}: only {free:.1f} GB free, under --min-free-gb {args.min_free_gb:g}")
                continue
            print(f"{video}: downloading ({free:.0f} GB free)", flush=True)
            run = subprocess.run(yt_dlp(args) + [
                "-f", wanted, "--no-playlist", "--write-info-json", "--retries", "10", "--fragment-retries", "10",
                "--concurrent-fragments", "4", "--match-filters", "!is_live & !is_upcoming",
                "--sleep-requests", "0.5", "-q",
                "-o", str(raw / "%(id)s.%(ext)s"), sources[video]["url"]], stderr=subprocess.PIPE, text=True)
            if raw_audio(video):
                ids.append(video)
            else:
                reason = (run.stderr.strip().splitlines() or ["skipped (still live, or not available)"])[-1]
                failures.append(f"{video}: {reason}")
    for failure in failures:
        print(f"FAILED {failure}", file=sys.stderr)
    if failures:
        print(f"If YouTube refuses (HTTP 403), update yt-dlp first ({UPDATE}), "
              "then try --cookies-from-browser safari.", file=sys.stderr)
    return ids, len(failures)


# ---------------------------------------------------------------- whole-video scan

def fetch_panns():
    if PANNS.exists():
        return
    PANNS.parent.mkdir(parents=True, exist_ok=True)
    print("Downloading the PANNs tagger (327 MB, CC-BY 4.0, doi:10.5281/zenodo.3987831)", flush=True)
    part = PANNS.with_suffix(".part")
    subprocess.run(["curl", "-fsSL", "--retry", "5", "-C", "-", "-o", str(part), PANNS_URL], check=True)
    digest = hashlib.md5(part.read_bytes()).hexdigest()
    if digest != PANNS_MD5:
        part.unlink()
        sys.exit(f"The PANNs download is damaged (md5 {digest}); run again.")
    part.replace(PANNS)


def device():
    import torch
    return "mps" if torch.backends.mps.is_available() else "cpu"


class Scanner:
    """Cnn14_DecisionLevelMax (Kong et al., PANNs) with harmony and level on the same 0.32 s frames."""

    def __init__(self):
        import torch
        fetch_panns()
        self.torch, self.device = torch, device()
        weights = torch.load(PANNS, map_location="cpu", weights_only=True)["model"]
        self.w = {k: v.to(self.device) for k, v in weights.items() if v.is_floating_point()}
        self.mel = self.w["logmel_extractor.melW"]
        self.window = torch.hann_window(1024, device=self.device)
        # A fixed random projection keeps distances between embeddings at an eighth of the size.
        self.project = (torch.randn(2048, 256, generator=torch.Generator().manual_seed(0)) / 256 ** 0.5).to(self.device)
        self.long = torch.hann_window(16_384, device=self.device)
        hz = np.fft.rfftfreq(16_384, 1 / RATE)
        pitch = 69 + 12 * np.log2(np.maximum(hz, 1) / 440)
        near = np.stack([np.exp(-0.5 * (((pitch - c + 6) % 12 - 6) / 0.35) ** 2) for c in range(12)])
        near *= (hz >= 65) & (hz <= 2100)
        self.chroma = torch.tensor(near, dtype=torch.float32, device=self.device)

    def norm(self, x, name):
        f = self.torch.nn.functional
        return f.batch_norm(x, self.w[f"{name}.running_mean"], self.w[f"{name}.running_var"],
                            self.w[f"{name}.weight"], self.w[f"{name}.bias"])

    def __call__(self, samples):
        """samples: a whole number of frames. Returns one row per frame for every feature."""
        torch, f, w = self.torch, self.torch.nn.functional, self.w
        count = len(samples) // STEP
        with torch.no_grad():
            x = torch.from_numpy(samples).to(self.device)
            power = torch.stft(x, 1024, 320, window=self.window, return_complex=True).abs() ** 2
            mel = 10 * torch.log10(torch.clamp(power.T @ self.mel, min=1e-10))
            h = self.norm(mel[None, :, None, :].transpose(1, 3), "bn0").transpose(1, 3).transpose(1, 2)
            for block in range(1, 7):
                for layer in (1, 2):
                    name = f"conv_block{block}"
                    h = f.conv2d(h, w[f"{name}.conv{layer}.weight"], padding=1)
                    h = f.relu(self.norm(h, f"{name}.bn{layer}"))
                if block < 6:
                    h = f.avg_pool2d(h, 2)
            h = h.mean(3)
            h = f.max_pool1d(h, 3, 1, 1) + f.avg_pool1d(h, 3, 1, 1)
            h = f.relu(f.linear(h[0].T, w["fc1.weight"], w["fc1.bias"]))
            tags = torch.sigmoid(f.linear(h, w["fc_audioset.weight"], w["fc_audioset.bias"]))[:count]
            padded = f.pad(x, (3072, 3072))
            long = torch.stft(padded, 16_384, STEP, window=self.long, center=False, return_complex=True).abs()
            level = (x[: count * STEP].view(count, 8, -1) ** 2).mean(2)
            out = {
                "music": tags[:, [27, 36, 137, 138]].amax(1),   # singing, rapping, music, instruments
                "speech": tags[:, [0, 1, 2, 4, 5]].amax(1),     # speech, talking, conversation, narration
                "voice": tags[:, [27, 36]].amax(1),
                "embed": (h @ self.project)[:count],
                "chroma": (torch.log1p(long).T @ self.chroma.T)[:count],
                "mel": mel[: count * 32].reshape(count, 32, -1).mean(1),
                "level": 10 * torch.log10(level + 1e-10),       # eight values per frame, dBFS
            }
            return {k: v.float().cpu().numpy() for k, v in out.items()}


def decode(path, rate, channels=1, start=None, length=None):
    command = ["ffmpeg", "-v", "error", "-nostdin"]
    command += ["-ss", f"{start:.3f}"] if start else []
    command += ["-t", f"{length:.3f}"] if length else []
    command += ["-i", str(path), "-vn", "-ac", str(channels), "-ar", str(rate), "-f", "f32le", "-"]
    return command


def scan(path, scanner, block=200, margin=6):
    """Features of the whole file, a block at a time: a six-hour stream never sits in memory."""
    process = subprocess.Popen(decode(path, RATE), stdout=subprocess.PIPE)
    parts = collections.defaultdict(list)
    size = STEP * 4
    held = np.zeros(margin * STEP, np.float32)     # `margin` frames before the block being scanned
    ended = False
    while not ended:
        want = (block + 2 * margin) * STEP - len(held)
        data = process.stdout.read(want * 4)
        ended = len(data) < want * 4
        held = np.concatenate([held, np.frombuffer(data[: len(data) // 4 * 4], np.float32)])
        if ended:
            useful = max(0, len(held) // STEP - margin)
            held = np.concatenate([held[: (margin + useful) * STEP], np.zeros(margin * STEP, np.float32)])
        else:
            useful = block
        if useful:
            features = scanner(held.copy())
            for name, values in features.items():
                parts[name].append(values[margin: margin + useful])
        held = held[useful * STEP:]
    if process.wait() != 0 or not parts:
        raise RuntimeError(f"ffmpeg could not read {path.name}")
    result = {name: np.concatenate(values) for name, values in parts.items()}
    # The block loop reads one margin past its end, so consecutive blocks join without a seam.
    return result


# ---------------------------------------------------------------- finding changes of song

def smooth(x, width):
    pad = width // 2
    return np.convolve(np.pad(x, (pad, width - 1 - pad), mode="edge"), np.ones(width) / width, mode="valid")


def talk(scan):
    """Someone talking, 0…1. Rap and singing also score as speech, so they are taken off."""
    return np.clip(scan["speech"] - scan["voice"], 0, 1)


def music_regions(scan, first=0.0, last=None):
    """Stretches (start, end), in frames, where music plays without stopping."""
    music = smooth(scan["music"], 7)
    loud = scan["level"].max(1) > -50
    on, state = np.zeros(len(music), bool), False
    for i, value in enumerate(music):
        state = value > (0.08 if state else 0.2)   # low: streamers play examples quietly
        on[i] = state
    # Music ends where the sound does, even if the smoothed tag lags behind (1 s of near silence).
    quiet = smooth((~loud).astype(float), 3) > 0.99
    on &= ~quiet
    on[: int(first / FRAME)] = False
    if last:
        on[int(last / FRAME):] = False
    edges = np.flatnonzero(np.diff(np.concatenate([[0], on.astype(int), [0]])))
    return [(a, b) for a, b in zip(edges[::2], edges[1::2]) if (b - a) * FRAME >= 3 * MIN_SIDE]


def unit(x):
    return x / (np.linalg.norm(x, axis=-1, keepdims=True) + 1e-9)


def sound(scan):
    """What the recording sounds like, apart from its harmony: tagger embedding and spectrum."""
    mel = scan["mel"] - scan["mel"].mean(1, keepdims=True)
    return np.concatenate([unit(scan["embed"]), mel / 40], 1)


def harmony(scan):
    return unit(scan["chroma"] - scan["chroma"].mean(1, keepdims=True))


def change_inputs(scan):
    """Per frame: vectors to compare between moments, and what is going on (music, talk, level)."""
    space, plain, chroma = np.load(SONG_SPACE), sound(scan), harmony(scan)
    centred = plain - space["mean"]
    later = np.concatenate([np.roll(chroma, -k, 0) for k in (0, 2, 4, 6)], 1) / 2   # 2 s of harmony in order
    vectors = [centred @ space["axes"], centred[:, :256], centred[:, 256:], chroma, later]
    state = np.stack([scan["music"], talk(scan), np.clip(scan["level"].max(1) / 60 + 1, -1, 1),
                      np.clip(scan["level"].min(1) / 60 + 1, -1, 1)], 1)
    return [v.astype(np.float32) for v in vectors], state.astype(np.float32)


CELLS = 48                   # each picture is 48 x 48 moments
SCALES = (1, 4)              # of 0.32 s and 1.28 s: 7.7 s and 31 s either side
SIMILAR = 5                  # kinds of likeness compared


class ChangeNet:
    """Finds changes of song in pictures of how alike the moments around each frame are.

    It sees only likenesses, never the sound itself, so it does not depend on which songs it was
    trained on. Two small convolutional networks (near and wide view) feed four outputs: the
    change is here; it is a blend, not a cut; seconds to the start and to the end of the overlap."""

    def __init__(self, weights=CHANGE_NET, on=None):
        import torch
        from torch import nn
        self.torch, self.device = torch, on or device()

        class Net(nn.Module):
            def __init__(self):
                super().__init__()
                def view():
                    layers, channels = [], SIMILAR
                    for width in (24, 32, 48, 64):
                        layers += [nn.Conv2d(channels, width, 3, padding=1), nn.BatchNorm2d(width), nn.ReLU(), nn.MaxPool2d(2)]
                        channels = width
                    return nn.Sequential(*layers, nn.Flatten(), nn.Dropout(0.3), nn.Linear(64 * 9, 64), nn.ReLU())
                def line():
                    return nn.Sequential(nn.Conv1d(5, 16, 5, stride=2, padding=2), nn.ReLU(), nn.Conv1d(16, 16, 5, stride=2, padding=2),
                                         nn.ReLU(), nn.Flatten(), nn.Linear(16 * 12, 32), nn.ReLU())
                self.views = nn.ModuleList(view() for _ in SCALES)
                self.lines = nn.ModuleList(line() for _ in SCALES)
                self.out = nn.Sequential(nn.Dropout(0.3), nn.Linear(96 * len(SCALES), 64), nn.ReLU(), nn.Linear(64, 4))

            def forward(self, pictures, lines):
                parts = [f(x) for f, x in zip(self.views, pictures)] + [f(x) for f, x in zip(self.lines, lines)]
                return self.out(torch.cat(parts, 1))

        self.net = Net().to(self.device)
        if weights:
            data = np.load(weights)
            self.net.load_state_dict({k: torch.from_numpy(np.asarray(data[k], np.int64 if "num_batches" in k else np.float32)) for k in data.files})
            self.net.eval()

    def store(self, path):
        np.savez_compressed(path, **{k: v.cpu().numpy() if "num_batches" in k else v.cpu().numpy().astype(np.float16)
                                     for k, v in self.net.state_dict().items()})

    def tables(self, inputs):
        """Running sums, so that the mean of any span is one subtraction."""
        torch, (vectors, state) = self.torch, inputs
        # float32 sums over hours of frames would lose the small differences, and the GPU has no float64.
        return [torch.from_numpy(np.concatenate([np.zeros((1, v.shape[1])), np.cumsum(v, 0, dtype=np.float64)]))
                for v in vectors + [state]]

    def pictures(self, tables, frames):
        torch, count = self.torch, len(tables[0]) - 1
        frames, images, lines = torch.as_tensor(np.asarray(frames)), [], []
        for scale in SCALES:
            low = frames[:, None] + (torch.arange(CELLS)[None] - CELLS // 2) * scale
            valid = (low >= 0) & (low + scale <= count)
            low = low.clamp(0, count - scale)
            means = [((t[low + scale] - t[low]) / scale).float().to(self.device) for t in tables]
            valid = valid.float().to(self.device)
            likeness = []
            for vector in means[:-1]:
                vector = vector / (vector.norm(dim=2, keepdim=True) + 1e-6) * valid[:, :, None]
                likeness.append(vector @ vector.transpose(1, 2))
            images.append(torch.stack(likeness, 1))
            lines.append(torch.cat([means[-1] * valid[:, :, None], valid[:, :, None]], 2).transpose(1, 2))
        return images, lines

    def __call__(self, inputs, batch=512):
        """For every frame: chance of a change, chance that it is a blend, start and end in seconds."""
        tables, count, rows = self.tables(inputs), len(inputs[1]), []
        with self.torch.no_grad():
            for first in range(0, count, batch):
                rows.append(self.net(*self.pictures(tables, np.arange(first, min(count, first + batch)))).cpu().numpy())
        rows = np.concatenate(rows).astype(np.float64)
        rows[:, :2] = 1 / (1 + np.exp(-rows[:, :2]))
        return rows


def find_changes(features, net, first=0.0, last=None):
    """[(frame, chance, blend, start, end, from, to)]: a change, the overlap the network sees in seconds
    of the video, and how far its two songs reach (frames), up to the neighbouring changes."""
    rows, found = net(change_inputs(features)), []
    for a, b in music_regions(features, first, last):
        chance, chosen, side = rows[a:b, 0], [], int(MIN_SIDE / FRAME)
        # Strongest first. A weak peak beside a stronger one is the same change seen twice; only a
        # strong one so close is a second change, such as the cut that ends a short example.
        for i in np.argsort(-chance):
            if chance[i] < CHANGE_PEAK:
                break
            if all(abs(i - j) * FRAME >= (3 if chance[i] >= 0.5 else 8) for j in chosen):
                chosen.append(int(i))
        chosen.sort()
        sure = {}
        for before, i, after in zip([-i for i in chosen[:1]] + chosen, chosen, chosen[1:] + [2 * (b - a)]):
            # In a long blend the middle is uncertain and the chance is spread over some seconds:
            # its sum, against that of a sure change, says how likely a change is at all.
            sure[i] = min(1.0, chance[max(0, (before + i) // 2, i - 9): min((i + after) // 2, i + 10)].sum() / 5.5)
        # A song reaches to the next change that is likely, not to every faint one.
        edges = [0] + [i for i in chosen if sure[i] >= 0.6] + [b - a]
        for i in chosen:
            before, after = max(e for e in edges if e < i or e == 0), min(e for e in edges if e > i)
            if sure[i] >= CHANGE_KEEP and min(i - before, after - i) >= side:
                at = (a + i) * FRAME
                _, blend, start, end = rows[a + i]
                found.append((a + i, float(sure[i]), float(blend), at + min(start, end), at + max(start, end), a + before, a + after))
    return found


# ---------------------------------------------------------------- measuring one transition

def fine_features(samples, low=100, high=10_000):
    """Log spectrum in 48 bands between two pitches, and harmony, every 0.1 s."""
    size, hop = 4096, int(FINE_RATE * FINE_HOP)
    padded = np.pad(samples, size // 2)
    count = len(samples) // hop
    frames = np.lib.stride_tricks.sliding_window_view(padded, size)[: count * hop: hop] * np.hanning(size)
    spectrum = np.abs(np.fft.rfft(frames, axis=1)).astype(np.float32)
    hz = np.fft.rfftfreq(size, 1 / FINE_RATE)
    bounds = np.geomspace(low, high, 49)
    bands = np.stack([np.log(spectrum[:, (hz >= lo) & (hz < max(hi, lo + 6))].mean(1) + 1e-3)
                      for lo, hi in zip(bounds, bounds[1:])], 1)
    pitch = np.round(69 + 12 * np.log2(np.maximum(hz, 1) / 440)).astype(int) % 12
    use = (hz >= low) & (hz <= 2100)
    chroma = np.stack([np.log1p(spectrum[:, use & (pitch == c)]).mean(1) for c in range(12)], 1)
    chroma = unit(chroma - chroma.mean(1, keepdims=True))
    bands -= bands.mean(1, keepdims=True)
    return np.concatenate([bands, chroma], 1)


def fit_swap(samples, centre, name):
    """(second, clearness 0…1) at which a stem passes from the first song to the second, or None.

    A discriminant between "only the first song" (well before) and "only the second" (well after) is
    followed through the middle, and the step that fits it best is the hand-over."""
    x = fine_features(samples, 30, 2000) if name == "bass" else fine_features(samples)
    use = np.ones(len(x), bool)
    if name == "vocals":                                   # pauses in the singing belong to neither song
        hop = int(FINE_RATE * FINE_HOP)
        use = 10 * np.log10((samples[: len(x) * hop].reshape(-1, hop) ** 2).mean(1) + 1e-10) > -45
    middle = int(centre / FINE_HOP)
    first, last = middle - int(min(80, middle / 2)), middle + int(min(80, (len(x) - middle) / 2))
    only_a, only_b = x[:first][use[:first]], x[last:][use[last:]]
    if min(len(only_a), len(only_b)) < 15:
        return None
    spread = (np.cov(only_a.T) * len(only_a) + np.cov(only_b.T) * len(only_b)) / (len(only_a) + len(only_b))
    spread += np.eye(len(spread)) * np.trace(spread) / len(spread) * 0.1
    axis = np.linalg.solve(spread, only_b.mean(0) - only_a.mean(0))
    low, high = only_a.mean(0) @ axis, only_b.mean(0) @ axis
    side = np.where(use, np.clip((x @ axis - low) / (high - low + 1e-9), -0.5, 1.5) - 0.5, 0)
    # Everything before the step should look like the first song and everything after like the second.
    balance = np.concatenate([[0], np.cumsum(np.abs(side) * np.sign(side))])
    at = np.arange(first, last + 1)
    step = int(at[balance[at].argmin()])
    # Clear if the frames of the 4 s on either side agree with the step.
    around = np.concatenate([-side[max(0, step - 40): step], side[step: step + 40]])
    return step * FINE_HOP, float(np.clip(2 * around.sum() / max(1, (around != 0).sum()), 0, 1))


def beat_labels(tracker, samples, start, end):
    """Tempo on both sides, and the share of beats in and around the overlap that come on time."""
    beats, downbeats = (np.asarray(b, float) for b in tracker(samples, FINE_RATE))
    out = {"bpmFrom": None, "bpmTo": None, "beatHold": None,
           "beats": [round(float(b), 3) for b in beats], "downbeats": [round(float(b), 3) for b in downbeats]}
    def period(times):
        gaps = np.diff(times)
        if len(gaps) < 6:
            return None
        median = np.median(gaps)
        near = gaps[np.abs(gaps / median - 1) < 0.1]
        return float(near.mean()) if len(near) >= 0.7 * len(gaps) else None  # else no steady beat
    before, after = period(beats[beats < start]), period(beats[beats > end])
    out["bpmFrom"] = round(60 / before, 2) if before else None
    out["bpmTo"] = round(60 / after, 2) if after else None
    if before and after:
        reach = 2 * max(before, after)
        inside = beats[(beats >= start - reach) & (beats <= end + reach)]
        if len(inside) >= 4:
            # A change to half or double time still holds the beat.
            folded = after * min((0.5, 1, 2), key=lambda m: abs(np.log(after * m / before)))
            gaps, at = np.diff(inside), (inside[1:] + inside[:-1]) / 2
            expected = np.interp(at, [start, max(end, start + 0.01)], [before, folded])
            on_time = np.min([np.abs(gaps / (expected * m) - 1) for m in (0.5, 1, 2)], 0) < 0.1
            out["beatHold"] = round(float((gaps * on_time).sum() / gaps.sum()), 3)
    return out


def has_pause(samples, start, end):
    """A fifth of a second or more of near silence at the change: a pause or an edit."""
    hop = FINE_RATE // 50
    level = 10 * np.log10((samples[: len(samples) // hop * hop].reshape(-1, hop) ** 2).mean(1) + 1e-10)
    around = level[max(0, int((start - 1) * 50)): int((end + 1) * 50)]
    quiet = around < max(-60, np.median(level) - 35)
    return bool(len(quiet) >= 10 and np.convolve(quiet, np.ones(10), "valid").max() >= 10)


def context_text(info, at):
    """What the uploader wrote about this moment: its chapter, and the last timestamp before it."""
    chapter = next((c.get("title") for c in info.get("chapters") or []
                    if c["start_time"] <= at < (c.get("end_time") or 1e9)), None)
    note = None
    for line in (info.get("description") or "").splitlines():
        stamp = re.search(r"\b(\d{1,2}(?::\d{2}){1,2})\b", line)
        if stamp and seconds(stamp.group(1)) <= at + 5:
            note = line.strip()
    return chapter, note


def guess(info, features, options):
    text = " ".join([info.get("title") or "", " ".join(info.get("tags") or []), info.get("description") or ""]).lower()
    if "kind" not in options:
        talking = float(((talk(features) > 0.4) & (features["music"] < 0.3)).mean())
        live = info.get("was_live") or re.search(r"\b(react\w*|livestream|stream(er|ing)?|vod|twitch)\b", (info.get("title") or "").lower())
        options = {**options, "kind": "reaction" if live or talking > 0.15 else "examples"}
    if "service" not in options:
        spotify, apple = "spotify" in text, bool(re.search(r"apple music|ios ?26|automix", text))
        options = {**options, "service": "mixed" if spotify and apple else "spotify" if spotify else "apple" if apple else None}
    return options


def verdict(clip):
    """What the clip can be used for, and why not training if so."""
    reasons, use = [], "train"
    if clip["pause"]:
        return "reject", ["pause at the change"]
    if clip["blend"] < 0.5 or clip["overlap"][1] - clip["overlap"][0] <= CUT_MAX:
        if (clip["beatHold"] or 0) < 0.95:
            return "reject", ["cut"]
        reasons.append("cut that keeps the beat")
    if clip["chance"] < CHANGE_SURE:
        reasons.append("unsure that the song changes")
    if clip["talkedOver"] > SPEECH_MAX:
        reasons.append("talked over")
    if clip["overlap"][0] < GOOD_SIDE or clip["seconds"] - clip["overlap"][1] < GOOD_SIDE:
        reasons.append("little of one song")
    return ("review" if reasons else "train"), reasons


def measure(path, video, features, change, tracker):
    _, chance, blend, seen_from, seen_to, lo, hi = change
    centre = (seen_from + seen_to) / 2
    begin, finish = max(lo * FRAME, centre - CONTEXT - 15), min(hi * FRAME, centre + CONTEXT + 15)
    run = subprocess.run(decode(path, FINE_RATE, 1, begin, finish - begin), capture_output=True, check=True)
    samples = np.frombuffer(run.stdout, np.float32)
    start, end = max(0.0, seen_from - begin), min(len(samples) / FINE_RATE, seen_to - begin)
    cut_from, cut_to = max(0.0, start - CONTEXT), min(len(samples) / FINE_RATE, end + CONTEXT)
    samples = samples[int(cut_from * FINE_RATE): int(cut_to * FINE_RATE)]
    start, end, begin = start - cut_from, end - cut_from, begin + cut_from
    talking = talk(features) > 0.4
    inside = talking[int((begin + start) / FRAME): int((begin + end) / FRAME) + 1]
    first = int(begin / FRAME)
    clip = {
        "id": f"{video}_{round((begin + (start + end) / 2) * 10):06d}", "video": video,
        "videoStart": round(begin, 3), "seconds": round(len(samples) / FINE_RATE, 3),
        "overlap": [round(start, 2), round(end, 2)], "chance": round(chance, 3), "blend": round(blend, 3),
        "pause": has_pause(samples, start, end), "talkedOver": round(float(inside.mean()), 3),
        "talkInClip": round(float(talking[first: int((begin + len(samples) / FINE_RATE) / FRAME) + 1].mean()), 3),
        **beat_labels(tracker, samples, start, end),
    }
    clip["use"], clip["why"] = verdict(clip)
    return clip


def print_of(features, at, reach=38):
    """Harmony of the 12 s either side of a moment, to recognise the same transition again."""
    centre, chroma = int(at / FRAME), harmony(features)
    index = np.arange(centre - reach, centre + reach)
    out = np.zeros((len(index), 12), np.float32)
    ok = (index >= 0) & (index < len(chroma))
    out[ok] = chroma[index[ok]]
    return out


def segment_video(video, options, scanner, net, tracker, rescan=False):
    path, work = raw_audio(video), ROOT / "work" / f"{video}.npz"
    work.parent.mkdir(parents=True, exist_ok=True)
    (ROOT / "clips").mkdir(exist_ok=True)
    started = time.time()
    if work.exists() and not rescan:
        features = dict(np.load(work))
    else:
        features = scan(path, scanner())
        np.savez(work, **{k: v.astype(np.float16) for k, v in features.items()})
    features = {k: v.astype(np.float32) for k, v in features.items()}
    info_path = ROOT / "raw" / f"{video}.info.json"
    info = json.loads(info_path.read_text()) if info_path.exists() else {}
    options = guess(info, features, options)
    for old in (ROOT / "clips").glob(f"{video}_*.flac"):
        if re.fullmatch(re.escape(video) + r"_\d+", old.stem):
            old.unlink()
    clips = []
    for change in find_changes(features, net(), options.get("from", 0.0), options.get("to")):
        clip = measure(path, video, features, change, tracker())
        at = clip["videoStart"] + sum(clip["overlap"]) / 2
        chapter, note = context_text(info, at)
        clip |= {"kind": options["kind"], "service": options["service"], "title": info.get("title"),
                 "url": f"https://www.youtube.com/watch?v={video}&t={int(max(0, at - 10))}s", "chapter": chapter, "note": note,
                 "print": np.round(print_of(features, at), 2).tolist()}
        clips.append(clip)
    music = sum(b - a for a, b in music_regions(features, options.get("from", 0.0), options.get("to"))) * FRAME
    uses = collections.Counter(c["use"] for c in clips)
    print(f"{video}: {len(features['music']) * FRAME / 60:.1f} min ({options['kind']}), {music / 60:.1f} min of music, "
          f"{uses['train']} train, {uses['review']} review, {uses['reject']} rejected, {time.time() - started:.0f} s", flush=True)
    write_json(ROOT / "work" / f"{video}.clips.json", clips)


# ---------------------------------------------------------------- stems

STEMS = ("drums", "bass", "other", "vocals")


def stem_label(samples, start, end, name):
    """How one stem changes hands between the songs. samples: 22.05 kHz mono; times in the clip."""
    hop = int(FINE_RATE * FINE_HOP)
    level = 10 * np.log10((samples[: len(samples) // hop * hop].reshape(-1, hop) ** 2).mean(1) + 1e-10)
    heard = level > -45
    first, last = int(start / FINE_HOP), int(np.ceil(end / FINE_HOP))
    before, after = heard[:first], heard[last:]
    label = {"before": round(float(before.mean()), 2) if len(before) else 0.0,
             "after": round(float(after.mean()), 2) if len(after) else 0.0,
             "level": [int(v) for v in np.maximum(level, -80).round()]}
    label["swap"] = label["leaves"] = label["enters"] = None
    if label["before"] >= 0.2 and label["after"] >= 0.2:
        swap = fit_swap(samples, (start + end) / 2, name)
        if swap:
            label["swap"], label["clear"] = round(swap[0], 2), round(swap[1], 2)
    # Silence in or beside the overlap says exactly when the first song's stem stops and the next one's starts.
    window = np.flatnonzero(heard[max(0, first - 40): last + 40])
    if len(window):
        times = (window + max(0, first - 40)) * FINE_HOP
        gaps = np.diff(times)
        if len(gaps) and gaps.max() >= 0.45:
            widest = int(gaps.argmax())
            label["leaves"], label["enters"] = round(float(times[widest] + FINE_HOP), 2), round(float(times[widest + 1]), 2)
        elif label["after"] < 0.2:
            label["leaves"] = round(float(times[-1] + FINE_HOP), 2)
        elif label["before"] < 0.2:
            label["enters"] = round(float(times[0]), 2)
    return label


def separate(part="1/1"):
    """Writes stems/ID.json for every clip that has audio, with HT-Demucs. Needs .venv-stems."""
    try:
        import torch
        from demucs.apply import apply_model
        from demucs.pretrained import get_model
    except ImportError:
        sys.exit("Stem labels need the other environment: .venv-stems/bin/python transition_dataset.py stems")
    (ROOT / "stems").mkdir(exist_ok=True)
    clips = [json.loads(line) for line in open(ROOT / "clips.jsonl", encoding="utf-8")]
    number, of = map(int, part.split("/"))
    model, started, count = None, time.time(), 0
    for clip in clips[number - 1::of]:
        target = ROOT / "stems" / f"{clip['id']}.json"
        if not clip["file"] or read_stems(clip):
            continue
        if model is None:
            model = get_model("htdemucs").eval()
        run = subprocess.run(decode(ROOT / clip["file"], 44_100, 2), capture_output=True, check=True)
        wav = torch.from_numpy(np.frombuffer(run.stdout, np.float32).reshape(-1, 2).T.copy())
        mean, spread = wav.mean(), wav.std() + 1e-8
        with torch.no_grad():
            stems = apply_model(model, ((wav - mean) / spread)[None], device=device(), split=True, overlap=0.25)[0]
        stems = (stems * spread + mean).cpu().numpy()
        start, end = clip["overlap"]
        labels = {name: stem_label(stems[model.sources.index(name)].mean(0)[::2].copy(), start, end, name) for name in STEMS}
        write_json(target, {"clip": [clip["videoStart"], clip["seconds"], clip["overlap"]], "stems": labels})
        count += 1
    print(f"{count} clips separated in {time.time() - started:.0f} s")


def read_stems(clip):
    """The stem labels of a clip without the level curves, or None if missing or made for another cut."""
    path = ROOT / "stems" / f"{clip['id']}.json"
    if not path.exists():
        return None
    data = json.loads(path.read_text())
    if data["clip"] != [clip["videoStart"], clip["seconds"], clip["overlap"]]:
        return None
    return {name: {k: v for k, v in stem.items() if k != "level"} for name, stem in data["stems"].items()}


# ---------------------------------------------------------------- the data set as a whole

def same_transition(a, b, slip=13):
    """Harmony of two clips agrees at some offset up to 4 s."""
    best = 0.0
    for lag in range(-slip, slip + 1):
        x, y = a[max(0, lag): len(a) + min(0, lag)], b[max(0, -lag): len(b) + min(0, -lag)]
        best = max(best, float((x * y).sum(1).mean()))
    return best >= SAME


SAME = 0.76                  # replays measure mostly 0.75 to 0.93, different transitions at most 0.73


def assemble():
    """Joins every video's clips: duplicates, splits, verdicts by hand, audio files and clips.jsonl."""
    order = {"train": 0, "review": 1, "reject": 2}
    clips = [c for path in sorted((ROOT / "work").glob("*.clips.json")) for c in json.loads(path.read_text())]
    verdicts = ROOT / "verdicts.tsv"
    if verdicts.exists():
        rows = [line.rstrip("\n").split("\t") for line in open(verdicts, encoding="utf-8") if line.strip() and line[0] != "#"]
        by_hand = {row[0]: row[1] for row in rows if len(row) > 1 and row[1] in order}
        for clip in clips:
            if clip["id"] in by_hand:
                clip["use"], clip["why"] = by_hand[clip["id"]], ["by hand"]
        for missing in by_hand.keys() - {c["id"] for c in clips}:
            print(f"verdicts.tsv: no clip {missing}", file=sys.stderr)

    # Copies of one transition: joined among the clips that could be used.
    parent = {c["id"]: c["id"] for c in clips}
    def root(x):
        while parent[x] != x:
            x = parent[x]
        return x
    usable = [c for c in clips if c["use"] != "reject"]
    prints = {c["id"]: np.array(c["print"], np.float32) for c in usable}
    likely = [c for c in usable if c["chance"] >= 0.6]     # faint finds resemble each other by accident
    for n, a in enumerate(likely):
        for b in likely[:n]:
            if root(a["id"]) != root(b["id"]) and same_transition(prints[a["id"]], prints[b["id"]]):
                parent[root(a["id"])] = root(b["id"])
    for clip in clips:
        clip["group"] = root(clip["id"])
    groups = collections.defaultdict(list)
    for clip in usable:
        groups[clip["group"]].append(clip)
    for members in groups.values():
        best = min(members, key=lambda c: (order[c["use"]], c["talkInClip"], -c["seconds"], c["id"]))
        for clip in members:
            clip["best"] = clip is best

    # Splits: whole videos, and videos that share a transition stay together. Earlier choices are kept,
    # so a test clip never becomes a training clip when videos are added.
    path = ROOT / "splits.json"
    splits = json.loads(path.read_text()) if path.exists() else {}
    family = {c["video"]: c["video"] for c in clips}
    def head(x):
        while family[x] != x:
            x = family[x]
        return x
    for members in groups.values():
        for clip in members[1:]:
            family[head(clip["video"])] = head(members[0]["video"])
    families = collections.defaultdict(set)
    for video in family:
        families[head(video)].add(video)
    share, counts = {"train": 0.8, "validation": 0.1, "test": 0.1}, collections.Counter()
    size = collections.Counter(c["video"] for c in usable if c["best"])
    for video, split in splits.items():
        counts[split] += size[video]
    for members in sorted(families.values(), key=lambda m: hashlib.sha1(min(m).encode()).hexdigest()):
        earlier = {splits[v] for v in members if v in splits}
        if len(earlier) > 1:
            print(f"now share a transition across splits, moved together: {', '.join(sorted(members))}", file=sys.stderr)
        split = next((s for s in ("test", "validation", "train") if s in earlier), None)
        if split is None:
            total = sum(counts.values()) + sum(size[v] for v in members)
            split = max(share, key=lambda s: share[s] * total - counts[s])
        for video in members:
            if splits.get(video) != split:
                counts[splits.get(video)] -= size[video]
                counts[split] += size[video]
                splits[video] = split
    write_json(path, splits)

    for clip in clips:
        clip["split"] = splits[clip["video"]]
        clip["file"] = None
        target = ROOT / "clips" / f"{clip['id']}.flac"
        if clip["use"] == "reject":
            target.unlink(missing_ok=True)
        else:
            if not target.exists():
                source = raw_audio(clip["video"])
                if source:
                    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-ss", f"{clip['videoStart']:.3f}", "-t", f"{clip['seconds']:.3f}",
                                    "-i", str(source), "-vn", "-ac", "2", "-ar", "44100", "-sample_fmt", "s16", str(target)], check=True)
            clip["file"] = f"clips/{target.name}" if target.exists() else None
        del clip["print"]
        clip["stems"] = read_stems(clip)
    temporary = ROOT / "clips.jsonl.tmp"
    temporary.write_text("".join(json.dumps(c, ensure_ascii=False) + "\n" for c in clips), encoding="utf-8")
    temporary.replace(ROOT / "clips.jsonl")


def status():
    path = ROOT / "clips.jsonl"
    if not path.exists():
        sys.exit("No clips yet.")
    clips = [json.loads(line) for line in open(path, encoding="utf-8")]
    distinct = [c for c in clips if c.get("best")]
    print(f"\n{len({c['video'] for c in clips})} videos with changes of song, {len(clips)} changes found")
    for use in ("train", "review", "reject"):
        some = [c for c in clips if c["use"] == use]
        why = collections.Counter(reason for c in some for reason in c["why"]).most_common()
        print(f"  {use:7} {len(some):4}" + (f"  ({', '.join(f'{n} {r}' for r, n in why)})" if why else ""))
    ready = [c for c in distinct if c["use"] == "train"]
    lengths = [c["overlap"][1] - c["overlap"][0] for c in ready]
    print(f"  {sum(c['stems'] is not None for c in clips)} clips have stem labels")
    print(f"  {len(ready)} different transitions ready to train on" + (f", overlap {np.median(lengths):.1f} s in the middle" if ready else ""))
    for field in ("split", "service", "kind"):
        print(f"    {field}: " + ", ".join(f"{k or 'unknown'} {n}" for k, n in collections.Counter(c[field] for c in ready).most_common()))
    print(f"  {path}")


def segment(args, ids=None):
    sources, made, failures = load_sources(), {}, 0

    def lazily(name, make):
        def get():
            if name not in made:
                made[name] = make()
            return made[name]
        return get

    def make_tracker():
        from beat_this.inference import Audio2Beats
        return Audio2Beats(checkpoint_path="final0", device=device(), dbn=False)

    # A different detector or different rules mean cutting again (from the saved scan, so quickly).
    version = hashlib.sha1(SONG_SPACE.read_bytes() + CHANGE_NET.read_bytes()
                           + repr((CHANGE_PEAK, CHANGE_KEEP, CHANGE_SURE, SPEECH_MAX, CUT_MAX, MIN_SIDE, GOOD_SIDE, CONTEXT)).encode()
                           + "".join(map(inspect.getsource, (talk, music_regions, change_inputs, ChangeNet, find_changes, measure,
                                                             beat_labels, has_pause, verdict, guess))).encode()).hexdigest()[:12]
    scanner, net, tracker = lazily("scanner", Scanner), lazily("net", ChangeNet), lazily("tracker", make_tracker)
    for video in ids if ids is not None else list(sources):
        if not raw_audio(video):
            print(f"{video}: not downloaded", file=sys.stderr)
            failures += 1
            continue
        done = ROOT / "work" / f"{video}.clips.json"
        stamp = ROOT / "work" / f"{video}.options.json"
        options = {k: v for k, v in sources.get(video, {}).items() if k != "url"}
        made_with = {**options, "detector": version}
        if done.exists() and not args.rescan and stamp.exists() and json.loads(stamp.read_text()) == made_with:
            continue
        try:
            segment_video(video, options, scanner, net, tracker, args.rescan)
            write_json(stamp, made_with)
        except (RuntimeError, subprocess.CalledProcessError) as error:
            print(f"FAILED {video}: {error}", file=sys.stderr)
            failures += 1
    if (ROOT / "work").exists():
        assemble()
        status()
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("run", "download"):
        sub = commands.add_parser(name)
        sub.add_argument("list")
        sub.add_argument("--video", type=int, metavar="HEIGHT", help="also keep the picture, at most this high (default: audio only)")
        sub.add_argument("--min-free-gb", type=float, default=5, help="stop downloading below this much free disk (default 5)")
        sub.add_argument("--cookies-from-browser", metavar="BROWSER", help="for videos YouTube shows only to signed-in people")
        sub.add_argument("--rescan", action="store_true", help="analyse again from the audio")
    sub = commands.add_parser("segment")
    sub.add_argument("ids", nargs="*")
    sub.add_argument("--rescan", action="store_true", help="analyse again from the audio")
    sub = commands.add_parser("stems")
    sub.add_argument("--part", default="1/1", metavar="N/OF", help="only every OF-th clip, to run several at once")
    commands.add_parser("status")
    args = parser.parse_args()
    ROOT.mkdir(parents=True, exist_ok=True)
    failures = 0
    if args.command in ("run", "download"):
        ids, failures = download(args)
        if args.command == "run":
            failures += segment(args, ids)
    elif args.command == "segment":
        failures = segment(args, args.ids or None)
    elif args.command == "stems":
        separate(args.part)
        assemble()
        status()
    else:
        status()
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
