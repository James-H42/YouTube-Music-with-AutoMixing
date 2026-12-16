#!/usr/bin/env python3
"""Builds the marketing images in docs/images from the screenshots in docs/marketing/shots.

Each image is an HTML page (written to docs/marketing/html/) with the app's real screenshots
framed inside a drawn MacBook Air or Android phone, rendered by WebKit (render.swift).

    python3 docs/marketing/build.py            # every image
    python3 docs/marketing/build.py card-lyrics  # one or more by name

Needs Pillow, and the renderer compiled once:
    swiftc -O docs/marketing/render.swift -o "$TMPDIR/mk-render"
WebKit snapshots need the Bash sandbox off in agent sessions.
"""
import html
import os
import subprocess
import sys
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
SHOTS = HERE / "shots"
# Apple Design Resources bezel. Licensed for mock-ups only and not redistributable, so it
# stays out of git: download "MacBook Air M5" from developer.apple.com/design/resources
# and put "MacBook Air M5 15-inch Silver.png" here as mba15-silver.png.
BEZEL = Path(os.environ.get("MK_BEZEL", HERE / "bezel" / "mba15-silver.png"))
PAGES = HERE / "html"
IMAGES = ROOT / "docs" / "images"
RENDER = Path(os.environ.get("MK_RENDER", Path(os.environ.get("TMPDIR", "/tmp")) / "mk-render"))
SCALE = 1.5  # CSS pixel to output pixel

# ---------------------------------------------------------------- devices

def mac(screen, width, overlay="", menu="Metrolist+", wallpaper=True):
    """A 15-inch MacBook Air, front view, using Apple's product bezel (see BEZEL). `width`
    is the layout width; the screen is 95.81 % of it and the bezel spills past it on
    both sides. `screen` is a 1440 x 900 window capture; `overlay` is extra HTML placed
    over the screen (sheets, popovers), positioned in percent of the desktop area."""
    return f"""
<div class="mac" style="font-size:{width / 100:.3f}px">
  <div class="screen">
    <div class="menubar">
      <span class="apple">&#xF8FF;</span><b>{html.escape(menu)}</b><span>File</span><span>Edit</span><span>View</span><span>Controls</span><span>Window</span><span>Help</span>
      <span class="right">{WIFI}{BATTERY}<span>Wed Dec 16&nbsp;&nbsp;9:41 AM</span></span>
    </div>
    <div class="desk{' wall' if wallpaper else ''}">
      <img class="window" src="{SHOTS / screen}">
      {overlay}
    </div>
  </div>
  <img class="bezel" src="{BEZEL}">
</div>"""


def phone(screen, width):
    """An Android phone (Pixel-style) holding a 1080 x 2400 screen capture."""
    return f"""
<div class="phone" style="font-size:{width / 100:.3f}px">
  <div class="btn b1"></div><div class="btn b2"></div>
  <div class="body"><div class="glass"><img src="{SHOTS / screen}"><div class="hole"></div></div></div>
</div>"""


WIFI = '<svg viewBox="0 0 20 14" class="ico"><path d="M10 13.2l2.4-2.9a3.9 3.9 0 0 0-4.8 0zM4.6 7.4l1.6 1.9a6 6 0 0 1 7.6 0l1.6-1.9a8.6 8.6 0 0 0-10.8 0zM1.4 3.6 3 5.5a11 11 0 0 1 14 0l1.6-1.9a13.6 13.6 0 0 0-17.2 0z" fill="currentColor"/></svg>'
BATTERY = '<svg viewBox="0 0 28 13" class="ico bat"><rect x=".7" y=".7" width="23.6" height="11.6" rx="3.4" fill="none" stroke="currentColor" stroke-opacity=".5" stroke-width="1.2"/><rect x="2.4" y="2.4" width="20.2" height="8.2" rx="2" fill="currentColor"/><path d="M25.8 4.4v4.2a2.2 2.2 0 0 0 0-4.2z" fill="currentColor" fill-opacity=".5"/></svg>'

# ---------------------------------------------------------------- page

CSS = """
*{box-sizing:border-box;margin:0;padding:0}
html,body{width:100%;height:100%;overflow:hidden}
body{font-family:-apple-system,"SF Pro Display","Helvetica Neue",sans-serif;-webkit-font-smoothing:antialiased;color:#0c1a30;
  background:linear-gradient(178deg,#fbfdff 0%,#eef5ff 38%,#dbe9fb 72%,#c9ddf6 100%);position:relative}
.glow{position:absolute;border-radius:50%;filter:blur(90px);opacity:.55}
.text{position:absolute;left:0;right:0;text-align:center;padding:0 80px}
h1{font-weight:700;letter-spacing:-.022em;line-height:1.04}
.sub{font-weight:500;color:#44546c;letter-spacing:-.006em;line-height:1.3;margin:14px auto 0;max-width:1380px}
.detail{color:#62728b;font-weight:500;margin-top:12px;letter-spacing:.002em}
.detail i{font-style:normal;color:#a3b2c7;padding:0 .55em}
.foot{position:absolute;left:0;right:0;bottom:22px;text-align:center;color:#7d8ba1;font-size:15px;font-weight:500}
.stage{position:absolute}

/* MacBook Air 15-inch: Apple's bezel PNG (3540 x 2300, screen at 329,218 size 2880 x 1864).
   1em = 1 % of the layout width, which is the screen width / .9581. */
.mac{width:100em;height:76.51em;position:relative}
.bezel{position:absolute;left:-8.88em;top:0;width:117.76em;height:76.51em;z-index:4;pointer-events:none}
.screen{position:absolute;left:2.065em;top:7.252em;width:95.81em;height:62.01em;overflow:hidden;background:#000}
.menubar{position:absolute;top:0;left:0;right:0;height:1.83em;display:flex;align-items:center;gap:1.15em;padding:0 1.3em;
  font-size:1em;color:#f5f5f7;background:rgba(18,20,28,.78);z-index:2;white-space:nowrap}
.menubar span,.menubar b{font-size:.74em}
.menubar b{font-weight:700}
.menubar .apple{font-size:.95em;margin-right:.2em}
.menubar .right{margin-left:auto;display:flex;align-items:center;gap:.9em}
.ico{height:.75em;width:auto}.ico.bat{height:.7em}
.desk{position:absolute;top:1.83em;left:0;right:0;bottom:0;overflow:hidden}
.desk.wall{background:radial-gradient(120% 90% at 20% 10%,#3b5aa8 0%,#1b2552 45%,#0a0f24 100%)}
.desk .window{position:absolute;left:0;top:0;width:100%;height:auto;border-radius:.7em .7em 0 0}

/* Android phone: 1em = 1 % of its width */
.phone{width:100em;position:relative}
.phone .body{padding:2.4em;border-radius:13.5em;background:#16171a;
  box-shadow:0 0 0 .7em #3a3c41,0 0 0 1em #1d1e21,0 4em 9em rgba(20,40,80,.35),inset 0 0 0 .3em #26272b}
.phone .glass{position:relative;border-radius:11.2em;overflow:hidden;aspect-ratio:1080/2400;background:#000}
.phone .glass img{width:100%;height:100%;display:block}
.phone .hole{position:absolute;top:2.9em;left:50%;width:3.6em;height:3.6em;margin-left:-1.8em;border-radius:50%;background:radial-gradient(circle at 40% 40%,#283048,#050507 62%)}
.phone .btn{position:absolute;right:-1.9em;width:1.2em;border-radius:.6em;background:linear-gradient(90deg,#2a2c30,#55585e)}
.phone .b1{top:30em;height:14em}.phone .b2{top:50em;height:24em}

/* overlays inside the Mac screen */
.sheet{position:absolute;border-radius:1.2em;box-shadow:0 2em 5em rgba(0,0,0,.55),0 0 0 .08em rgba(255,255,255,.12)}
.dim{position:absolute;inset:0;background:rgba(0,0,0,.38)}
.pop{position:absolute;filter:drop-shadow(0 1.2em 2.4em rgba(0,0,0,.5))}
.brand{display:flex;align-items:center;gap:26px}
.brand img{width:104px;height:104px;border-radius:23px;box-shadow:0 10px 30px rgba(20,40,90,.25)}
"""


def page(width, height, body, glows=()):
    glow = "".join(
        f'<div class="glow" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;background:{c}"></div>' for x, y, w, h, c in glows
    )
    return f"""<!DOCTYPE html><html><head><meta charset="utf-8"><style>{CSS}</style></head>
<body style="width:{width}px;height:{height}px">{glow}{body}</body></html>"""


def text_block(top, title, sub, detail=(), size=62, sub_size=25):
    d = f'<div class="detail" style="font-size:{round(sub_size * .72)}px">{"<i>·</i>".join(html.escape(x) for x in detail)}</div>' if detail else ""
    return f"""<div class="text" style="top:{top}px"><h1 style="font-size:{size}px">{html.escape(title)}</h1>
<div class="sub" style="font-size:{sub_size}px">{html.escape(sub)}</div>{d}</div>"""


# ---------------------------------------------------------------- the images

W, H = 1600, 1000
MAC_W = 870          # layout width of the MacBook on a feature card (bezel is 1.18x wider)
MAC_X = (W - MAC_W) // 2
MAC_Y = 222
EQ_MAC_W = 1180     # the equalizer card shows a larger MacBook; its base runs off the bottom


def card(title, sub, device_html, detail=(), foot="", glow="#9ec5ff", glow2="#c9b8ff", top=62, x=None, y=None):
    x = MAC_X if x is None else x
    y = MAC_Y if y is None else y
    body = text_block(top, title, sub, detail) + f'<div class="stage" style="left:{x}px;top:{y}px">{device_html}</div>'
    if foot:
        body += f'<div class="foot">{html.escape(foot)}</div>'
    return page(W, H, body, glows=[(MAC_X - 160, 380, 700, 520, glow), (MAC_X + 520, 300, 680, 560, glow2)])


def sheet_overlay(image, top_pct, width_pct):
    """A sheet (or panel window) over the dimmed main window, centred; width_pct is its width in
    points as a percentage of the 1440-point window, so it keeps its real size."""
    w = width_pct
    return f'<div class="dim"></div><img class="sheet" src="{SHOTS / image}" style="left:{(100 - w) / 2:.2f}%;top:{top_pct:.2f}%;width:{w:.2f}%">'


def images():
    out = {}
    out["card-automix"] = card(
        "Transitions a DJ would plan",
        "AutoMix gives every pair of songs its own mix, built from their beats, key, phrases and known samples.",
        mac("automix-transition.jpg", MAC_W),
        detail=("Blend", "Lyric match", "Sound match", "Sample match", "Tempo match", "Fade"),
        glow="#ffb3d1", glow2="#b9a8ff")
    out["card-automix-editor"] = card(
        "Understand and Customize Transitions",
        "Every AutoMix transition comes with reasoning. Choose AutoMix recommendations or create your own unique mix.",
        mac("automix-playing.jpg", MAC_W, overlay=sheet_overlay("automix-editor.png", 4.5, 43.05)),
        detail=("Tempo and key for both songs", "Stems for vocals, drums and bass", "Planned on your Mac"),
        glow="#ffc9a8", glow2="#a8c8ff")
    out["card-local"] = card(
        "Bring your music",
        "FLAC, ALAC, WAV, AIFF, MP3 and Dolby Atmos files join your library. Bit-perfect playback for lossless files.",
        mac("local-music.jpg", MAC_W),
        detail=("Bit-perfect at each file's own sample rate", "Your files are never changed"),
        glow="#9fe3c9", glow2="#a8c8ff")
    out["card-versions"] = card(
        "Multiple Versions, One Page",
        "Own local files of an album you also stream? Switch between versions from the same shared album page.",
        mac("your-name-hires.jpg", MAC_W),
        detail=("Streamed (YouTube Music)", "Lossless", "Hi-Res Lossless", "Dolby Atmos"),
        glow="#a8e0ff", glow2="#c8b8ff")
    out["card-lyrics"] = card(
        "Read every word",
        "Synced lyrics with romanization for Japanese, Korean, Chinese, Cyrillic, Greek and Thai.",
        mac("lyrics-yoasobi.jpg", MAC_W),
        detail=("Japanese with dictionary readings", "Korean in Revised Romanization", "Chinese in pinyin"),
        glow="#c6b3ff", glow2="#ffb8d8")
    out["card-karaoke"] = card(
        "Karaoke Mode",
        "Remove vocals or reduce vocal volume to sing along with synchronized lyrics.",
        mac("karaoke-abba.jpg", MAC_W, overlay=KARAOKE_POPOVER),
        detail=("Vocals separated on your Mac", "Any song, streamed or your own"),
        glow="#ffd0a8", glow2="#ffb3e6")
    out["card-video"] = card(
        "Watch the video",
        "Official music videos, full screen and ad-free, up to 4K.",
        mac("video-virtual-insanity.jpg", MAC_W),
        foot="4K needs hardware AV1 decoding (M3 or later).",
        glow="#a8d8ff", glow2="#d2c1ff")
    out["card-equalizer"] = card(
        "Tuned to your headphones",
        "Search for your model's AutoEq profile, or shape up to ten filters yourself.",
        mac("home.jpg", EQ_MAC_W, overlay=sheet_overlay("equalizer.png", 4.0, 62.0)),
        detail=("Parametric filters", "Preamp", "Presets", "Limiter against clipping"),
        glow="#b0f0e0", glow2="#a8c0ff", x=(W - EQ_MAC_W) // 2)
    out["card-free"] = card(
        "Music without ads",
        "Free and open source. Stream songs, albums and music videos from YouTube Music with no ads.",
        mac("home.jpg", MAC_W),
        detail=("No subscription needed", "Sign in to sync your likes, playlists, albums and artists"),
        glow="#ffc2c2", glow2="#a8c8ff")
    out["card-native"] = card(
        "At home on your Mac",
        "A native SwiftUI app with Liquid Glass, keyboard shortcuts and a mini player. No web wrapper.",
        mac("artist.jpg", MAC_W),
        detail=("Now Playing and media keys", "Menu bar player", "macOS 26 and later"),
        glow="#c0d4ff", glow2="#e2c0ff")
    # Phone and Mac, the same song: the phone runs Metrolist for Android (v14.1.0) itself.
    pw = 262
    remote = (text_block(62, "Your phone is the remote",
                         "Pair Metrolist for Android with your Mac to play, pause, skip, seek and queue from the couch.",
                         detail=("Same Wi-Fi", "Six-digit pairing", "AutoMix keeps running on the Mac"))
              + f'<div class="stage" style="left:205px;top:{MAC_Y + 40}px">{mac("remote-mac.jpg", 820)}</div>'
              + f'<div class="stage" style="left:1185px;top:{MAC_Y + 24}px">{phone("remote-phone.png", pw)}</div>'
              + '<div class="foot">Phone: Metrolist for Android 14.1, a separate app by its own developers.</div>')
    out["card-remote"] = page(W, H, remote, glows=[(120, 380, 760, 540, "#a8d0ff"), (980, 260, 520, 640, "#d6c4ff")])
    return out


KARAOKE_POPOVER = ""  # filled in at run time from the capture's printed position


def banner(width=1600, height=800, mac_w=740, title_size=96, tag_size=40):
    icon = ROOT / "docs" / "images" / "icon.png"
    body = f"""
<div style="position:absolute;left:{width * .05:.0f}px;top:{height * .2:.0f}px;width:{width * .39:.0f}px">
  <div class="brand"><img src="{icon}"><h1 style="font-size:{title_size}px">Metrolist+</h1></div>
  <div style="font-size:{tag_size}px;font-weight:650;letter-spacing:-.018em;line-height:1.15;margin-top:34px;color:#0c1a30">YouTube Music, native to macOS.</div>
  <div style="font-size:{tag_size * .7:.0f}px;font-weight:500;line-height:1.35;margin-top:16px;color:#44546c">Ad-free streaming, smart AutoMix transitions and your own lossless files, in one library.</div>
  <div style="font-size:{tag_size * .48:.0f}px;font-weight:500;margin-top:26px;color:#62728b">Free and open source<i style="font-style:normal;color:#a3b2c7;padding:0 .55em">·</i>macOS 26 and later</div>
</div>
<div class="stage" style="left:{width - mac_w * 1.0888 - width * .035:.0f}px;top:{(height - mac_w * .7651) / 2 - mac_w * .02:.0f}px">{mac("automix-transition.jpg", mac_w)}</div>"""
    return page(width, height, body, glows=[(width - mac_w - 120, 120, 640, 520, "#ffb8d6"), (width - 520, 260, 560, 520, "#b0a8ff")])


def render(name, markup, width, height):
    PAGES.mkdir(exist_ok=True)
    page_file = PAGES / f"{name}.html"
    page_file.write_text(markup, encoding="utf-8")
    png = Path(os.environ.get("TMPDIR", "/tmp")) / f"{name}.png"
    subprocess.run([str(RENDER), str(page_file), str(png), str(width), str(height), str(SCALE)], check=True)
    Image.open(png).convert("RGB").save(IMAGES / f"{name}.jpg", quality=90, optimize=True, progressive=True)
    print(f"docs/images/{name}.jpg")


def main():
    global KARAOKE_POPOVER
    pos = (SHOTS / "karaoke-popover.txt")
    if pos.exists():
        # "x y w h" in points within the 1440 x 900 window.
        x, y, w, h = map(float, pos.read_text().split())
        KARAOKE_POPOVER = f'<img class="pop" src="{SHOTS / "karaoke-popover.png"}" style="left:{x / 14.4:.2f}%;top:{y / 9:.2f}%;width:{w / 14.4:.2f}%">'
    wanted = set(sys.argv[1:])
    jobs = {k: (v, W, H) for k, v in images().items()}
    jobs["banner"] = (banner(), 1600, 800)
    jobs["social-preview-3.0"] = (banner(1280, 640, mac_w=560, title_size=78, tag_size=33), 1280, 640)
    for name, (markup, w, h) in jobs.items():
        if not wanted or name in wanted:
            render(name, markup, w, h)


if __name__ == "__main__":
    main()
