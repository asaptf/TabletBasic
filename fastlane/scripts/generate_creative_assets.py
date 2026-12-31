#!/usr/bin/env python3
"""Draws the app icon and the App Store Header and Search images.

Needs Pillow and JetBrains Mono in /Library/Fonts. Run from anywhere:

    python3 fastlane/scripts/generate_creative_assets.py            store images
    python3 fastlane/scripts/generate_creative_assets.py --icon a   and the app icon
    python3 fastlane/scripts/generate_creative_assets.py --video    and the store videos (needs ffmpeg)

App Store Connect keeps every uploaded image, so a changed image needs a new version
in its file name.

The torus is not a picture: torus_frame() repeats TORUS.BAS
(QBEngine/Sources/QBEngine/Support/SamplePrograms/Torus.swift) step by step on a
320x200 screen, so the art shows what the program really draws in the app.
"""
import argparse
import json
import math
import subprocess
from pathlib import Path

from PIL import Image, ImageCms, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
STORE = ROOT / 'fastlane/creative/en-US'
ICONS = ROOT / 'QuickBasic/Assets.xcassets/AppIcon.appiconset'
SRGB = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
FONTS = Path('/Library/Fonts')  # JetBrains Mono, SIL Open Font License

# --- QBTheme.swift -------------------------------------------------------
BLUE = (0, 0, 170)
NAVY = (0, 0, 128)            # immediate window
BAR = (184, 184, 184)         # 0.72 gray bars
DIALOG = (219, 219, 219)
CYAN = (0, 170, 170)
YELLOW = (255, 255, 85)
GREEN_GO = (0, 107, 0)
RED_STOP = (170, 0, 0)
WHITE = (255, 255, 255)
BLACK = (0, 0, 0)
SHADOW = (0, 0, 43)           # black at 0.75 over the blue page
LINE_NO = (179, 217, 255)
# BasicSyntaxHighlighter.dosBlue
SYN = {
    'plain': (255, 255, 255), 'kw': (140, 242, 255), 'str': (255, 235, 115),
    'com': (140, 242, 166), 'num': (255, 191, 140), 'ln': (255, 166, 217),
}


def font(px, weight='ExtraBold'):
    return ImageFont.truetype(str(FONTS / f'JetBrainsMono-{weight}.ttf'), int(round(px)))


# --- TORUS.BAS, line for line --------------------------------------------
RING, TUBE, FAT, TILT, TURN, BANDS = 36, 18, .42, 1.05, .45, 3
PI = 3.141593
HUES, SHADES, FIRST = 36, 6, 16


def torus_palette(shift, dark=.25):
    pal = {}
    for h in range(HUES):
        ang = 2 * PI * ((h + shift) % HUES) / HUES
        r = 31 + 31 * math.cos(ang)
        g = 31 + 31 * math.cos(ang - 2 * PI / 3)
        b = 31 + 31 * math.cos(ang + 2 * PI / 3)
        for s in range(SHADES):
            k = dark + (1 - dark) * s / (SHADES - 1)
            pal[FIRST + h * SHADES + s] = tuple(int(c * k) * 255 // 63 for c in (r, g, b))
    return pal


def torus_indexed(tilt=TILT, drawn=None):
    """Returns a 200x320 grid of palette entries (0 = untouched screen).
    `drawn` stops after that many tiles, as if the program were still painting."""
    P = {}
    for r in range(RING + 1):
        for t in range(TUBE + 1):
            a = 2 * PI * r / RING
            b = 2 * PI * t / TUBE
            x = (1 + FAT * math.cos(b)) * math.cos(a)
            y = (1 + FAT * math.cos(b)) * math.sin(a)
            z = FAT * math.sin(b)
            y2 = y * math.cos(tilt) - z * math.sin(tilt)
            z2 = y * math.sin(tilt) + z * math.cos(tilt)
            x3 = x * math.cos(TURN) - y2 * math.sin(TURN)
            y3 = x * math.sin(TURN) + y2 * math.cos(TURN)
            size = 360 / (5 - z2)
            P[r, t] = (160 + x3 * size, 100 - y3 * size, z2)
    tiles = []
    for r in range(RING):
        for t in range(TUBE):
            z = (P[r, t][2] + P[r + 1, t][2] + P[r, t + 1][2] + P[r + 1, t + 1][2]) / 4
            a = 2 * PI * (r + .5) / RING
            b = 2 * PI * (t + .5) / TUBE
            ny = math.cos(b) * math.sin(a) * math.cos(tilt) - math.sin(b) * math.sin(tilt)
            nz = math.cos(b) * math.sin(a) * math.sin(tilt) + math.sin(b) * math.cos(tilt)
            nx = math.cos(b) * math.cos(a) * math.cos(TURN) - ny * math.sin(TURN)
            ny = math.cos(b) * math.cos(a) * math.sin(TURN) + ny * math.cos(TURN)
            light = .75 * nz + .5 * ny - .35 * nx
            shade = max(0, min(SHADES - 1, math.floor(1 + light * SHADES)))
            hue = (r * HUES * BANDS // RING) % HUES
            tiles.append((z, r, t, FIRST + hue * SHADES + shade))
    tiles.sort(key=lambda q: q[0])
    scr = [[0] * 320 for _ in range(200)]
    for _, r, t, ink in tiles[:drawn]:
        left, right = [319] * 200, [0] * 200
        top, bottom = 199, 0
        c = [P[r, t], P[r + 1, t], P[r + 1, t + 1], P[r, t + 1]]
        for i in range(4):
            x1, y1, _ = c[i]
            x2, y2, _ = c[(i + 1) % 4]
            steps = int(abs(x2 - x1) + abs(y2 - y1)) + 1
            for s in range(steps + 1):
                xi = round(x1 + (x2 - x1) * s / steps)
                yi = round(y1 + (y2 - y1) * s / steps)
                if 0 <= yi <= 199:
                    left[yi] = min(left[yi], xi)
                    right[yi] = max(right[yi], xi)
                    top, bottom = min(top, yi), max(bottom, yi)
        for y in range(top, bottom + 1):
            for x in range(max(0, left[y]), min(319, right[y]) + 1):
                scr[y][x] = ink
    return scr


_SCR = {}


def torus_frame(shift, dark=.25, tilt=TILT, drawn=None):
    """RGBA 320x200 image of frame SHIFT, transparent where the screen is untouched."""
    if (tilt, drawn) not in _SCR:
        _SCR[tilt, drawn] = torus_indexed(tilt, drawn)
    scr = _SCR[tilt, drawn]
    pal = torus_palette(shift, dark)
    im = Image.new('RGBA', (320, 200), (0, 0, 0, 0))
    px = im.load()
    for y in range(200):
        for x in range(320):
            if scr[y][x]:
                px[x, y] = pal[scr[y][x]] + (255,)
    return im


def torus_sprite(shift, scale, shadow=0, shadow_color=SHADOW, dark=.25, tilt=TILT, drawn=None):
    """Cropped torus, every BASIC pixel `scale` px wide, with an optional hard shadow
    `shadow` BASIC pixels down and right. Returns an RGBA image."""
    t = torus_frame(shift, dark, tilt, drawn)
    t = t.crop(torus_frame(shift, dark, tilt).getbbox())
    w, h = t.size
    canvas = Image.new('RGBA', (w + shadow, h + shadow), (0, 0, 0, 0))
    if shadow:
        sh = Image.new('RGBA', t.size, shadow_color + (255,))
        canvas.paste(sh, (shadow, shadow), t.split()[3])
    canvas.alpha_composite(t)
    return canvas.resize((canvas.width * scale, canvas.height * scale), Image.NEAREST)


# --- small drawing helpers -----------------------------------------------
def shadow_box(d, box, fill, s, off, border=0, shadow=SHADOW, outline=BLACK):
    x0, y0, x1, y1 = [v * s for v in box]
    o = off * s
    d.rectangle([x0 + o, y0 + o, x1 + o, y1 + o], fill=shadow)
    d.rectangle([x0, y0, x1, y1], fill=fill)
    if border:
        d.rectangle([x0, y0, x1, y1], outline=outline, width=int(border * s))


def finish(im, size):
    return im.resize(size, Image.LANCZOS).convert('RGB')


def save(im, path):
    im.save(path, optimize=True, icc_profile=SRGB)
    print(path.relative_to(ROOT), im.size, im.mode)


# --- icons ---------------------------------------------------------------
ICON_SHIFT = 12


def icon_a():
    """The torus from TORUS.BAS on the blue page, with a hard shadow.
    The dark side is lighter and the hole more open than in the program, to read at 40 px."""
    S = 4
    im = Image.new('RGB', (1024 * S, 1024 * S), BLUE)
    sp = torus_sprite(ICON_SHIFT, 4 * S, shadow=7, dark=.45, tilt=.8)
    # optical centre: ignore the shadow when centring
    tw, th = sp.width - 7 * 4 * S, sp.height - 7 * 4 * S
    x = (1024 * S - tw) // 2 - 12 * S
    y = (1024 * S - th) // 2 - 12 * S
    im.paste(sp, (x, y), sp)
    return finish(im, (1024, 1024))


B_GLYPH = ["XXXXXX.",
           "XX...XX",
           "XX...XX",
           "XXXXXX.",
           "XX...XX",
           "XX...XX",
           "XXXXXX."]


def icon_b():
    """The app in three bands (gray bar, blue page, cyan status) with a pixel B and a cursor."""
    S = 2
    im = Image.new('RGB', (1024 * S, 1024 * S), BLUE)
    d = ImageDraw.Draw(im)
    band = 128
    d.rectangle([0, 0, 1024 * S, band * S], fill=BAR)
    d.rectangle([0, (1024 - band) * S, 1024 * S, 1024 * S], fill=CYAN)
    c = 60                                   # one "pixel"
    total = (7 + 1 + 4) * c
    x0 = (1024 - total) // 2 + 10
    y0 = (1024 - 7 * c) // 2
    sh = 24

    def cells(col):
        for r, row in enumerate(B_GLYPH):
            for q, ch in enumerate(row):
                if ch == 'X':
                    yield (x0 + q * c, y0 + r * c, x0 + (q + 1) * c, y0 + (r + 1) * c), col
        yield (x0 + 8 * c, y0 + 6 * c, x0 + 12 * c, y0 + 7 * c), 'cursor'

    for (bx0, by0, bx1, by1), _ in cells(None):
        d.rectangle([(bx0 + sh) * S, (by0 + sh) * S, (bx1 + sh) * S - 1, (by1 + sh) * S - 1], fill=SHADOW)
    for (bx0, by0, bx1, by1), kind in cells(None):
        d.rectangle([bx0 * S, by0 * S, bx1 * S - 1, by1 * S - 1], fill=YELLOW if kind == 'cursor' else WHITE)
    return finish(im, (1024, 1024))


def icon_c():
    """The Run key: the yellow dialog button with a stepped play arrow."""
    S = 2
    im = Image.new('RGB', (1024 * S, 1024 * S), BLUE)
    d = ImageDraw.Draw(im)
    key, off = 600, 48
    x0 = (1024 - key - off) // 2
    y0 = (1024 - key - off) // 2
    shadow_box(d, (x0, y0, x0 + key, y0 + key), YELLOW, S, off, border=14)
    # stepped arrow on a 9-row grid
    rows, c = 9, 36
    ax = x0 + (key - 5 * c) // 2 + 14
    ay = y0 + (key - rows * c) // 2
    for r in range(rows):
        n = min(r, rows - 1 - r) + 1
        d.rectangle([ax * S, (ay + r * c) * S, (ax + n * c) * S - 1, (ay + (r + 1) * c) * S - 1], fill=BLACK)
    return finish(im, (1024, 1024))


def write_app_icon(im):
    """Fills every size the asset catalog lists, and the 1024 px copy for the store."""
    for entry in json.loads((ICONS / 'Contents.json').read_text())['images']:
        side = round(float(entry['size'].split('x')[0]) * int(entry['scale'][0]))
        save(im.resize((side, side), Image.LANCZOS), ICONS / entry['filename'])
    save(im, ROOT / 'fastlane/assets/app-icon-1024.png')


# --- store images --------------------------------------------------------
CODE_FIRST_LINE = 39
CODE = '''SCREEN 13
SetColors 0
BuildCorners
BuildTiles
SortTiles 1, RING * TUBE

FOR I = 1 TO RING * TUBE
    DrawTile ORDER%(I)
NEXT I

FOR FRAME = 1 TO FRAMES
    SetColors FRAME
    IF UCASE$(INKEY$) = "Q" THEN EXIT FOR
    SLEEP .03
NEXT FRAME
PRINT "Torus complete"
END'''.split('\n')
CODE_RIGHT_LINE = 162
CODE_RIGHT = '''SUB SetColors (SHIFT)
    FOR H = 0 TO HUES - 1
        ANGLE = 2 * PI * ((H + SHIFT) MOD HUES) / HUES
        RED = 31 + 31 * COS(ANGLE)
        GREEN = 31 + 31 * COS(ANGLE - 2 * PI / 3)
        BLUE = 31 + 31 * COS(ANGLE + 2 * PI / 3)
        FOR S = 0 TO SHADES - 1
            K = .25 + .75 * S / (SHADES - 1)
            PALETTE FIRST + H * SHADES + S, 65536 * INT(BLUE * K) + 256 * INT(GREEN * K) + INT(RED * K)
        NEXT S
    NEXT H
END SUB'''.split('\n')
KEYWORDS = {'SUB', 'MOD', 'COS', 'INT', 'PALETTE', 'SCREEN', 'FOR', 'TO', 'NEXT', 'IF', 'THEN', 'EXIT', 'SLEEP', 'PRINT', 'END', 'UCASE$', 'INKEY$'}


def tokens(line):
    import re
    for m in re.finditer(r'"[^"]*"|[A-Za-z][A-Za-z0-9]*[$%]?|\.?\d+|\s+|.', line):
        t = m.group(0)
        if t.startswith('"'):
            yield t, 'str'
        elif t.upper() in KEYWORDS and t.isupper():
            yield t, 'kw'
        elif t[0].isdigit() or (t[0] == '.' and len(t) > 1):
            yield t, 'num'
        else:
            yield t, 'plain'


def mix(c, bg, a):
    return tuple(round(c[i] * a + bg[i] * (1 - a)) for i in range(3))


def draw_code(d, x, y, px, lead, s, alpha, first=CODE_FIRST_LINE, lines=CODE, gutter=True, active=()):
    f = font(px * s, 'Medium')
    cw = f.getlength('M')
    for i, line in enumerate(lines):
        yy = (y + i * lead) * s
        if gutter:
            n = str(first + i)
            d.text((x * s - cw * 2 - f.getlength(n), yy), n, font=f, fill=mix(SYN['ln'], BLUE, alpha * .8))
        cx = x * s
        for t, kind in tokens(line):
            if t.strip():
                d.text((cx, yy), t, font=f, fill=mix(SYN[kind], BLUE, 1 if first + i in active else alpha))
            cx += cw * len(t)
    if gutter:
        gx = x * s - cw
        d.line([gx, (y - lead * .4) * s, gx, (y + len(lines) * lead) * s], fill=mix(BAR, BLUE, .35), width=max(1, s))


def chrome(d, W, H, s, bar_h, px, margin, tab='TORUS.BAS', details=True, button='run'):
    """Menu bar, title rule with the file tab, status line: the frame of the real editor."""
    f = font(px * s, 'Medium')
    fb = font(px * s, 'Bold')
    d.rectangle([0, 0, W * s, bar_h * s], fill=BAR)
    x = margin * s
    for word in ('File', 'Edit', 'View', 'Run', 'Help') if details else ():
        d.text((x, bar_h * s / 2), word, font=f, fill=BLACK, anchor='lm')
        x += f.getlength(word) + f.getlength('MM') * 1.4
    # Run button, top right
    bw, bh = px * 5.2, bar_h * .56
    bx1 = W - margin
    by0 = (bar_h - bh) / 2
    off = px * .14
    down = off if button == 'pressed' else 0      # a pressed key covers its own shadow
    shadow_box(d, (bx1 - bw + down, by0 + down, bx1 + down, by0 + bh + down), RED_STOP if button == 'stop' else GREEN_GO,
               s, off - down, border=max(1, px * .05), shadow=(46, 46, 46))
    d.text(((bx1 - bw / 2 + down) * s, (by0 + bh / 2 + down) * s), '\u25a0 Stop' if button == 'stop' else '\u25ba Run',
           font=fb, fill=WHITE, anchor='mm')
    # title rule and tab
    ry = (bar_h + px * 1.0) * s
    d.line([margin * .4 * s, ry, (W - margin * .4) * s, ry], fill=mix(WHITE, BLUE, .55), width=max(1, round(px * .05 * s)))
    tw = f.getlength(tab) + f.getlength('MM')
    d.rectangle([W * s / 2 - tw / 2, ry - px * .62 * s, W * s / 2 + tw / 2, ry + px * .62 * s], fill=BAR)
    d.text((W * s / 2, ry), tab, font=f, fill=BLACK, anchor='mm')
    # status line
    d.rectangle([0, (H - bar_h) * s, W * s, H * s], fill=CYAN)
    if not details:
        return
    d.text((margin * s, (H - bar_h / 2) * s), '<F1=Help> <F5=Run> <F6=Output> <F8=Step> <F9=Breakpoint>', font=f, fill=BLACK, anchor='lm')
    d.text(((W - margin) * s, (H - bar_h / 2) * s), '39:1', font=f, fill=BLACK, anchor='rm')


HEADLINE = ('Learn BASIC.', 'Make it run.')
STORE_SHIFT = 12


TORUS_SHADOW = 6


def store_page(W, H, safe, torus_scale, head_px, bar_h, ui_px, margin, code=None, label_px=None, details=True,
               typed=None, cursor=False, button='run', active=()):
    """The page without its torus, drawn at twice the size, and the place of the torus.
    `typed` letters of the second headline are there; `active` code lines are lit."""
    S = 2
    sx, sy, sw, sh = safe
    im = Image.new('RGB', (W * S, H * S), BLUE)
    d = ImageDraw.Draw(im)
    chrome(d, W, H, S, bar_h, ui_px, margin, details=details, button=button)
    for block in code or ():
        draw_code(d, s=S, active=active, **block)

    # subject: the torus, right half of the safe area
    sp = torus_sprite(STORE_SHIFT, torus_scale, shadow=TORUS_SHADOW)
    tw, th = sp.width, sp.height - TORUS_SHADOW * torus_scale   # shadow stays inside the safe area too
    # message: two lines, left half of the safe area
    f = font(head_px * S)
    hw = f.getlength(HEADLINE[0]) / S
    lead = head_px * 1.22
    fl = font((label_px or head_px * .3) * S, 'Bold')
    label_h = (label_px or head_px * .3)
    block_h = label_h + head_px * .5 + lead + head_px * .78
    gap = sw - hw - tw
    assert gap > 0, gap
    inner = min(gap, head_px * .6)
    left = sx + (gap - inner) / 2
    ty = sy + (sh - th) / 2
    tx = left + hw + inner

    y = sy + (sh - block_h) / 2
    d.text((left * S, y * S), 'TabletBasic', font=fl, fill=(85, 255, 255), anchor='lt')
    y += label_h + head_px * .5
    d.text((left * S, y * S), HEADLINE[0], font=f, fill=WHITE, anchor='lt')
    base = (y + lead) * S - d.textbbox((0, 0), HEADLINE[1], font=f, anchor='ls')[1]
    text = HEADLINE[1][:typed]
    d.text((left * S, base), text, font=f, fill=YELLOW, anchor='ls')
    if cursor:
        cx, cw = left * S + f.getlength(text), f.getlength('M')
        d.rectangle([cx + cw * .08, base + head_px * S * .06, cx + cw * .92, base + head_px * S * .16], fill=YELLOW)
    return im, (tx, ty)


def store_image(W, H, safe, torus_scale, **look):
    im, (tx, ty) = store_page(W, H, safe, torus_scale, **look)
    sp = torus_sprite(STORE_SHIFT, torus_scale * 2, shadow=TORUS_SHADOW)
    im.paste(sp, (round(tx * 2), round(ty * 2)), sp)
    return finish(im, (W, H))


# --- store videos --------------------------------------------------------
# Apple loops them without sound: 5 to 30 seconds, 30 or 60 frames a second.
FPS = 30
TYPE, PRESS, DRAW, RUN = 6, 36, 42, 102      # first frame of each scene
FRAMES = 342
HOLD = 2                                     # video frames for one step of the palette
POSTER = RUN + HOLD * (HUES + STORE_SHIFT)   # the frame that looks like the still image
LINES_DRAW, LINES_RUN = (45, 46, 47), (49, 50, 51, 52, 53, 170)


def store_video(path, look, k=1):
    """Types the headline, presses Run and lets TORUS.BAS paint and turn its colors.
    `k` scales the page down; torus pixels stay whole."""
    W, H = round(look['W'] * k), round(look['H'] * k)
    scale = round(look['torus_scale'] * k)
    assert scale == look['torus_scale'] * k
    pages = {}

    def page(**state):
        key = tuple(state.items())
        if key not in pages:
            im, at = store_page(**look, **state)
            pages[key] = finish(im, (W, H)), tuple(round(v * k / 2) * 2 for v in at)
        return pages[key]

    count = RING * TUBE
    out = subprocess.Popen(
        ['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', f'{W}x{H}', '-r', str(FPS), '-i', '-',
         '-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=stereo', '-shortest',
         '-vf', 'scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_int,format=yuv420p',
         '-c:v', 'libx264', '-preset', 'slow', '-crf', '12', '-profile:v', 'high', '-g', str(FPS), '-threads', '4',
         '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-color_range', 'tv',
         '-c:a', 'aac', '-b:a', '256k', '-movflags', '+faststart', str(path)], stdin=subprocess.PIPE)
    for n in range(FRAMES):
        if n < PRESS:
            typed = min(len(HEADLINE[1]), max(0, n - TYPE) // 2)
            im, at = page(typed=typed, cursor=True, button='run')
            sp = None
        elif n < DRAW:
            im, at = page(typed=None, cursor=False, button='pressed')
            sp = None
        elif n < RUN:
            im, at = page(typed=None, cursor=False, button='stop', active=LINES_DRAW)
            sp = torus_sprite(0, scale, TORUS_SHADOW, drawn=count * (n - DRAW + 1) // (RUN - DRAW))
        else:
            im, at = page(typed=None, cursor=False, button='stop', active=LINES_RUN)
            sp = torus_sprite((n - RUN) // HOLD % HUES, scale, TORUS_SHADOW)
        if sp:
            im = im.copy()
            im.paste(sp, at, sp)
        out.stdin.write(im.tobytes())
    out.stdin.close()
    if out.wait():
        raise SystemExit('ffmpeg failed')
    print(path, f'{path.stat().st_size / 1e6:.1f} MB, preview frame at {POSTER / FPS:.2f} s')


# Apple's safe areas: x, y, width, height
HEADER_SAFE = (1097, 493, 1646, 661)
SEARCH_SAFE = (836, 765, 2168, 1030)


HEADER = dict(W=3840, H=1646, safe=HEADER_SAFE, torus_scale=3, head_px=112, label_px=64, bar_h=132, ui_px=40, margin=96,
              code=[dict(x=196, y=330, px=32, lead=56, alpha=.5),
                    dict(x=2900, y=470, px=32, lead=56, alpha=.5, first=CODE_RIGHT_LINE, lines=CODE_RIGHT)])
SEARCH = dict(W=3840, H=2560, safe=SEARCH_SAFE, torus_scale=4, head_px=156, label_px=96, bar_h=190, ui_px=56, margin=120,
              details=False)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--icon', choices='abc', help='also draw the app icon: a torus, b letter, c Run key')
    parser.add_argument('--video', choices=('header', 'search', 'both'), nargs='?', const='both', help='also make the videos')
    args = parser.parse_args()
    if args.icon:
        write_app_icon({'a': icon_a, 'b': icon_b, 'c': icon_c}[args.icon]())

    save(store_image(**HEADER), STORE / 'tabletbasic-header-v2.png')
    save(store_image(**SEARCH), STORE / 'tabletbasic-search-results-v2.png')
    if args.video in ('header', 'both'):
        store_video(STORE / 'tabletbasic-header-v2.mp4', HEADER)
    if args.video in ('search', 'both'):
        # 3840x2560 is more than H.264 level 5.2 allows, 2880x1920 plays everywhere.
        store_video(STORE / 'tabletbasic-search-results-v2.mp4', SEARCH, k=.75)


if __name__ == '__main__':
    main()
