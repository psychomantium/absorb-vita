#!/usr/bin/env python3
"""Generate Absorb Vita's original branding art (book + headphones emblem).

Outputs:
  vita/livearea/icon0.png    128x128   8-bit indexed
  vita/livearea/bg0.png      840x500   8-bit indexed
  vita/livearea/startup.png  280x158   8-bit indexed
  vita/splash.png            960x544   8-bit PNG
  vita/livearea/template.xml
"""

import os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIVEAREA = os.path.join(ROOT, 'vita', 'livearea')
VITA = os.path.join(ROOT, 'vita')

BG = '#0C0E12'
PANEL = '#10161D'
PANEL2 = '#111B22'
BORDER = '#1E2A38'
MINT = '#6EE7B7'
BLUE = '#93C5FD'
CREAM = '#F3F4F6'
MUTED = '#8E9AAE'
PAGE_LINE = '#94A3B8'
DARK_LINE = '#0C0E12'

FONT_BOLD = '/usr/share/fonts/google-noto/NotoSans-Bold.ttf'
FONT_REG = '/usr/share/fonts/google-noto/NotoSans-Regular.ttf'


def u(v, s):
    return int(round(v * s))


def emblem(draw, cx, cy, unit):
    """Draw an open book with headphones. All coordinates in design units."""
    def P(x, y):
        return (cx + x * unit, cy + y * unit)

    def W(v):
        return max(1, int(round(v * unit)))

    # Headphone band
    box = [P(-34, -46), P(34, 24)]
    draw.arc(
        [int(box[0][0]), int(box[0][1]), int(box[1][0]), int(box[1][1])],
        180, 360, fill=BLUE, width=W(5)
    )
    # Ear cups
    for sign in (-1, 1):
        x0 = cx + sign * 37 * unit
        y0 = cy + 4 * unit
        w = 11 * unit
        h = 23 * unit
        draw.rounded_rectangle(
            [int(x0 - w / 2), int(y0 - h / 2), int(x0 + w / 2), int(y0 + h / 2)],
            radius=int(4.5 * unit), fill=MINT,
        )

    # Book cover (slightly larger than pages)
    cover = [
        P(-35, -9), P(0, -3), P(35, -9),
        P(35, 33), P(0, 40), P(-35, 33),
    ]
    draw.polygon(cover, fill=MINT)
    # Pages
    pages = [
        P(-32, -5), P(0, 1), P(32, -5),
        P(32, 30), P(0, 36), P(-32, 30),
    ]
    draw.polygon(pages, fill=CREAM)
    # Spine line
    draw.line([P(0, -3), P(0, 36)], fill=DARK_LINE, width=W(2.2))
    # Page text lines
    for y in (12, 19, 26):
        draw.line([P(-26, y), P(-7, y)], fill=PAGE_LINE, width=W(1.6))
        draw.line([P(7, y), P(26, y)], fill=PAGE_LINE, width=W(1.6))
    # Bookmark ribbon on the right page
    ribbon = [P(10, -2), P(17, -3), P(17, 12), P(13.5, 8.5), P(10, 12)]
    draw.polygon(ribbon, fill=BLUE)


def save_indexed(im, path, colors=128):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    im = im.convert('RGB')
    q = im.quantize(colors=colors, method=Image.Quantize.MEDIANCUT,
                    dither=Image.Dither.NONE)
    q.save(path, optimize=True)


def make_icon():
    S = 4
    W = H = 128 * S
    im = Image.new('RGB', (W, H), BG)
    d = ImageDraw.Draw(im)
    # Rounded plate and subtle inner glow
    d.rounded_rectangle([u(4, S), u(4, S), u(124, S), u(124, S)],
                        radius=u(24, S), fill=PANEL, outline=BORDER, width=u(2, S))
    d.ellipse([u(18, S), u(16, S), u(110, S), u(108, S)], fill=PANEL2)
    emblem(d, W / 2, H / 2 + 2 * S, 1.18 * S)
    im = im.resize((128, 128), Image.Resampling.LANCZOS)
    save_indexed(im, os.path.join(LIVEAREA, 'icon0.png'), 128)


def make_bg():
    S = 2
    W, H = 840 * S, 500 * S
    im = Image.new('RGB', (W, H), BG)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([u(14, S), u(14, S), u(826, S), u(486, S)],
                        radius=u(22, S), outline=BORDER, width=u(2, S))
    # Soft diagonal bands
    d.polygon([(u(510, S), u(14, S)), (u(660, S), u(14, S)),
               (u(420, S), u(486, S)), (u(270, S), u(486, S))], fill='#0E1319')
    # Emblem medallion right of centre, keeping left side quiet for the shell UI
    d.ellipse([u(470, S), u(70, S), u(800, S), u(400, S)], fill=PANEL2)
    d.ellipse([u(500, S), u(100, S), u(770, S), u(370, S)], fill=PANEL)
    emblem(d, u(635, S), u(250, S), 2.75 * S)
    im = im.resize((840, 500), Image.Resampling.LANCZOS)
    save_indexed(im, os.path.join(LIVEAREA, 'bg0.png'), 128)


def make_startup():
    S = 4
    W, H = 280 * S, 158 * S
    im = Image.new('RGB', (W, H), BG)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([u(6, S), u(6, S), u(274, S), u(152, S)],
                        radius=u(16, S), fill=PANEL, outline=MINT, width=u(2, S))
    emblem(d, u(68, S), u(79, S), 0.74 * S)
    f_title = ImageFont.truetype(FONT_BOLD, u(25, S))
    f_sub = ImageFont.truetype(FONT_REG, u(12, S))
    d.text((u(124, S), u(55, S)), 'Absorb Vita', font=f_title, fill=CREAM)
    d.text((u(126, S), u(89, S)), 'Audiobookshelf', font=f_sub, fill=BLUE)
    im = im.resize((280, 158), Image.Resampling.LANCZOS)
    save_indexed(im, os.path.join(LIVEAREA, 'startup.png'), 96)


def make_splash():
    S = 2
    W, H = 960 * S, 544 * S
    im = Image.new('RGB', (W, H), BG)
    d = ImageDraw.Draw(im)
    d.ellipse([u(352, S), u(68, S), u(608, S), u(324, S)], fill=PANEL2)
    d.ellipse([u(380, S), u(96, S), u(580, S), u(296, S)], fill=PANEL)
    emblem(d, W / 2, u(198, S), 1.72 * S)
    f_title = ImageFont.truetype(FONT_BOLD, u(48, S))
    f_sub = ImageFont.truetype(FONT_REG, u(20, S))
    f_small = ImageFont.truetype(FONT_REG, u(13, S))

    def center_text(y, text, font, fill):
        box = d.textbbox((0, 0), text, font=font)
        tw = box[2] - box[0]
        d.text(((W - tw) / 2, y), text, font=font, fill=fill)

    center_text(u(364, S), 'Absorb Vita', f_title, CREAM)
    center_text(u(432, S), 'Audiobookshelf client for PS Vita', f_sub, BLUE)
    center_text(u(500, S), 'Open source  ·  offline downloads  ·  MP3 · M4A/AAC · WAV · FLAC',
                f_small, MUTED)
    im = im.resize((960, 544), Image.Resampling.LANCZOS)
    os.makedirs(VITA, exist_ok=True)
    im.save(os.path.join(VITA, 'splash.png'), optimize=True)


def main():
    os.makedirs(LIVEAREA, exist_ok=True)
    make_icon()
    make_bg()
    make_startup()
    make_splash()
    with open(os.path.join(LIVEAREA, 'template.xml'), 'w') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<livearea style="psmobile" format-ver="01.00" content-rev="1">\n'
                '  <livearea-background>\n'
                '    <image>bg0.png</image>\n'
                '  </livearea-background>\n'
                '  <gate>\n'
                '    <startup-image>startup.png</startup-image>\n'
                '  </gate>\n'
                '</livearea>\n')
    print('art written to', VITA)


if __name__ == '__main__':
    main()
