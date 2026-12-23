#!/usr/bin/env python3
"""Draws screens with our own test lines, to measure finding and reading on Linux.

  draw_screens.py OUTPUT [languages, or "all"] [scripts-check.tsv]

The last one draws the lines the reading rules were never tuned on.

Each language gets four screens: light and dark, at 2x and 1x. They hold menus, buttons, list rows with
icons, a table, bold headings, small text and a banner, and things that are no text: icons, a photo, a
chart and window buttons. Beside each picture (PGM) is a .tsv with the box and the text of every line.

Needs Pillow with raqm, and the Noto fonts (Ubuntu: fonts-noto-core).
"""
import os, random, re, sys
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FONTS = "/usr/share/fonts/truetype/noto"
SCRIPTS = {"bn": "Bengali", "as": "Bengali", "hi": "Devanagari", "mr": "Devanagari", "ne": "Devanagari", "ta": "Tamil",
           "te": "Telugu", "kn": "Kannada", "ml": "Malayalam", "gu": "Gujarati", "pa": "Gurmukhi", "si": "Sinhala",
           "he": "Hebrew", "ur": "Arabic", "fa": "Arabic", "km": "Khmer", "my": "Myanmar", "lo": "Lao", "ka": "Georgian",
           "hy": "Armenian", "el": "", "am": "Ethiopic", "en": ""}
RTL = {"he", "ur", "fa"}
S = 4  # drawn larger and shrunk, which gives soft edges without hinting, like macOS


def fixtures(name):
    out = {}
    for row in open(f"{ROOT}/Tests/Fixtures/{name}", encoding="utf-8"):
        if not row.startswith("#"):
            code, kind, text = row.rstrip("\n").split("\t")
            out.setdefault(code, []).append((kind, text))
    return out


def font(lang, px, bold, serif, latin):
    script = "" if latin else SCRIPTS[lang]
    weight = "Bold" if bold else "Regular"
    for name in ([f"NotoSerif{script}"] if serif else []) + [f"NotoSans{script}"]:
        path = f"{FONTS}/{name}-{weight}.ttf"
        if os.path.exists(path):
            return ImageFont.truetype(path, round(px * S), layout_engine=ImageFont.Layout.RAQM)
    raise SystemExit(f"no font for {lang}")


def runs(text, lang):
    """Pieces that need the same font. Spaces stay with the piece before them."""
    out = []
    for c in text:
        latin = lang not in ("el",) and ord(c) < 0x250
        if c in " .,":
            latin = out[-1][0] if out else latin
        if c == "?":  # not every Noto font has one
            latin = True
        if out and out[-1][0] == latin:
            out[-1][1] += c
        else:
            out.append([latin, c])
    if lang in RTL:
        # A number keeps its place among right-to-left words, so "27.3 GB" shows as "GB 27.3".
        split = []
        for latin, t in out:
            number = re.match(r"([\d.,/%]+)( )(\D.*)", t) if latin else None
            split += [[True, number[1]], [True, "\0" + number[3]]] if number else [[latin, t]]
        out = split
        # The space after a word is on its left.
        for one, other in zip(out, out[1:]):
            if one[0] and one[1].endswith(" "):
                one[1], other[1] = one[1].rstrip(), " " + other[1]
        for part in out:
            if part[1].startswith("\0"):
                part[1] = part[1][1:] + " "
    return out


class Screen:
    def __init__(self, width, height, scale, dark):
        self.scale, self.dark = scale, dark
        self.image = Image.new("RGB", (width * scale, height * scale), "#1e1e1e" if dark else "#ffffff")
        self.draw = ImageDraw.Draw(self.image)
        self.lines = []

    def rect(self, x, y, w, h, fill=None, outline=None, radius=0, width=1):
        k = self.scale
        self.draw.rounded_rectangle([x * k, y * k, (x + w) * k - 1, (y + h) * k - 1], radius * k, fill, outline, width * (k if radius else 1))

    def text(self, x, y, text, lang, px=13, bold=False, serif=False, color=None, right=None, kind="plain",
             row=None, limit=None):
        """Draws one line. x and y in points; `right` aligns to that edge instead. `row` is the height to center it in,
        and words that don't fit in `limit` are left out."""
        k, size = self.scale, px * self.scale
        color = color or ("#ebebeb" if self.dark else "#1d1d1f")
        parts = [(font(lang, size, bold, serif, latin), t, latin) for latin, t in runs(text, lang)]
        widths = [f.getlength(t, direction="rtl" if lang in RTL and not latin else "ltr") for f, t, latin in parts]
        total = sum(widths)
        if limit and total > limit * k * S and " " in text:
            return self.text(x, y, text.rsplit(" ", 1)[0], lang, px, bold, serif, color, right, kind, row, limit)
        if limit and total > limit * k * S:
            return self.text(x, y, text, lang, px - 1, bold, serif, color, right, kind, row, limit)
        ascent = max(f.getmetrics()[0] for f, _, _ in parts)
        height = max(sum(f.getmetrics()) for f, _, _ in parts)
        mask = Image.new("L", (int(total) + 8 * S, height + 8 * S), 0)
        pen = ImageDraw.Draw(mask)
        cursor = 4 * S
        order = list(zip(parts, widths))
        for (f, t, latin), w in (reversed(order) if lang in RTL else order):
            pen.text((cursor, 4 * S + ascent), t, 255, font=f, anchor="ls", direction="rtl" if lang in RTL and not latin else "ltr")
            cursor += w
        mask = mask.resize((mask.width // S, mask.height // S), Image.BOX)
        left = int((right * k if right else x * k + mask.width) - mask.width)
        top = int(y * k + (((row or 0) * k - height / S) / 2 if row else 0)) - 4
        self.image.paste(color, (left, top), mask)
        box = mask.point(lambda v: 255 if v > 60 else 0).getbbox()
        self.lines.append((left + box[0], top + box[1], left + box[2], top + box[3], kind, text))

    def icon(self, x, y, size, kind):
        k = self.scale
        a, b, c, d = x * k, y * k, (x + size) * k, (y + size) * k
        ink = "#d0d0d0" if self.dark else "#444444"
        w = max(1, round(1.4 * k))
        if kind == 0:
            self.draw.ellipse([a, b, c, d], None, ink, w)
            self.draw.line([a + (c - a) * .3, (b + d) / 2, (a + c) / 2, d - (d - b) * .28, c - (c - a) * .22, b + (d - b) * .3], ink, w)
        elif kind == 1:
            self.draw.rounded_rectangle([a, b + 2 * k, c, d - k], 2 * k, "#4a90e2")
        elif kind == 2:
            for i in range(3):
                self.draw.line([a, b + (i + 1) * (d - b) / 4, c, b + (i + 1) * (d - b) / 4], ink, w)
        elif kind == 3:
            self.draw.ellipse([a, b, a + (c - a) * .7, b + (d - b) * .7], None, ink, w)
            self.draw.line([a + (c - a) * .6, b + (d - b) * .6, c, d], ink, w)
        else:
            self.draw.polygon([((a + c) / 2, b), (c, d), (a, d)], None, ink, w)


def photo(width, height, seed):
    """Something like a landscape: soft areas, texture and hard edges."""
    r = random.Random(seed)
    base = Image.effect_noise((width // 6 + 1, height // 6 + 1), 90).resize((width, height), Image.BICUBIC)
    fine = Image.effect_noise((width, height), 40)
    out = Image.merge("RGB", (base, Image.blend(base, fine, .5), Image.blend(base, fine, .3)))
    pen = ImageDraw.Draw(out)
    for _ in range(14):
        x, y, s = r.randrange(width), r.randrange(height), r.randrange(8, max(9, height // 3))
        pen.ellipse([x, y, x + s, y + s // 2], tuple(r.randrange(256) for _ in range(3)))
        pen.line([x, y, x + r.randrange(-s, s), y - s], tuple(r.randrange(256) for _ in range(3)), 2)
    return out


def screen(lang, lines, scale, dark, seed):
    r = random.Random(seed)
    tall = max(1.0, sum(font(lang, 13, False, False, False).getmetrics()) / S / 19)
    row = round(26 * tall)
    height = 60 + 9 * row + 5 * row + 40 + 130
    s = Screen(760, height, scale, dark)
    k = scale
    todo = list(lines)
    r.shuffle(todo)
    # Words of our own lines in another order, so that there are more lines to read.
    words = [w for kind, t in lines if kind == "plain" for w in t.split()]

    def another():
        return "plain", " ".join(r.sample(words, min(len(words), r.choice([2, 3, 4]))))

    def take():
        return todo.pop() if todo else another()
    rtl = lang in RTL

    def put(x, y, width, h, item, **options):
        s.text(x, y, item[1], lang, right=x + width if rtl else None, kind=item[0], row=h, limit=width, **options)
    # Title bar
    s.rect(0, 0, 760, 30, "#2d2d2d" if dark else "#ececec")
    for i, c in enumerate(["#ff5f57", "#febc2e", "#28c840"]):
        s.rect(12 + i * 20, 9, 12, 12, c, radius=6)
    put(300, 0, 300, 30, another(), bold=True)
    for i in range(6):
        s.icon(620 + i * 23, 8, 14, i % 5)
    s.rect(0, 30, 760, 1, "#000000" if dark else "#d0d0d0")
    # Sidebar with icons
    s.rect(0, 31, 200, height - 31, "#262626" if dark else "#f3f3f5")
    for i in range(9):
        y = 40 + i * (row + 4)
        if i == 2:
            s.rect(8, y, 184, row, "#0a64d8", radius=6)
        s.icon(174 if rtl else 14, y + (row - 15) / 2, 15, i % 5)
        put(36 if not rtl else 14, y, 154, row, another() if i % 3 else ("plain", min((t for q, t in lines if q == "plain"), key=len)),
            px=12, color="#ffffff" if i == 2 else None)
    # Main column: a heading, the fixture lines, some smaller and grey
    put(224, 34, 500, 40, take(), px=17, bold=True)
    for i in range(9):
        put(224, 74 + i * row, 330, row, take(), px=11 if i % 4 == 3 else 13, serif=i % 5 == 4,
            color=("#9a9a9a" if dark else "#6e6e73") if i % 4 == 3 else None)
    # Table with separators
    below = 80 + 9 * row
    for i in range(5):
        y = below + i * (row + 2)
        s.rect(216, y, 330, 1, "#3a3a3a" if dark else "#e0e0e0")
        put(224, y + 1, 310, row + 1, take())
    # Buttons
    below += 5 * (row + 2) + 6
    for i, (fill, ink) in enumerate([("#0a64d8", "#ffffff"), (None, None), ("#c0392b", "#ffffff")]):
        x = 224 + i * 172
        s.rect(x, below, 160, row + 2, fill, None if fill else ("#6a6a6a" if dark else "#c0c0c0"), radius=7)
        put(x + 10, below, 140, row + 2, another(), px=12, color=ink)
    # A photo, a chart and a banner
    s.image.paste(photo(180 * k, 130 * k, seed), (568 * k, 90 * k))
    for i in range(12):
        bar = r.randrange(10, 110)
        s.rect(572 + i * 15, 370 - bar, 9, bar, "#5aa469")
    s.rect(216, below + row + 10, 530, row + 8, "#5b3a00" if dark else "#fff3cd", radius=5)
    s.icon(724 if rtl else 222, below + row + 14 + (row - 16) / 2, 16, 4)
    put(248, below + row + 10, 470, row + 8, take())
    return s


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    wanted = sys.argv[2].split(",") if len(sys.argv) > 2 and sys.argv[2] != "all" else None
    for lang, lines in fixtures(sys.argv[3] if len(sys.argv) > 3 else "scripts.tsv").items():
        if wanted and lang not in wanted:
            continue
        for look, (scale, dark) in {"2x-light": (2, False), "2x-dark": (2, True), "1x-light": (1, False), "1x-dark": (1, True)}.items():
            s = screen(lang, lines, scale, dark, len(look) * 7 + scale + sum(map(ord, lang)))
            s.image.convert("L").save(f"{out}/{lang}-{look}.pgm")
            with open(f"{out}/{lang}-{look}.tsv", "w", encoding="utf-8") as f:
                for line in s.lines:
                    f.write("\t".join(map(str, line)) + "\n")


main()
