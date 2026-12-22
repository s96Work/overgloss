"""Draws Resources/AppIcon.icns: two speech bubbles, the front one set in accent blue.

Needs Pillow. Run from the repository root: python3 tools/icon/make_icon.py
The shapes are ours; no font or outside picture is used.
"""
import io
import struct

from PIL import Image, ImageDraw, ImageFilter

S = 1024 * 2  # drawn at twice the size, then reduced


def gradient(top, bottom):
    column = Image.new("RGB", (1, S))
    for y in range(S):
        t = y / S
        column.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return column.resize((S, S))


def box(x0, y0, x1, y1):
    return [round(v * S) for v in (x0, y0, x1, y1)]


def bubble(draw, x0, y0, x1, y1, tail, fill):
    draw.rounded_rectangle(box(x0, y0, x1, y1), radius=round(0.07 * S), fill=fill)
    draw.polygon([(round(x * S), round(y * S)) for x, y in tail], fill=fill)


def bars(draw, x, y, widths, fill, height=0.034, gap=0.03):
    for width in widths:
        draw.rounded_rectangle(box(x, y, x + width, y + height), radius=round(height * S / 2), fill=fill)
        y += height + gap


icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
plate = Image.new("L", (S, S), 0)
ImageDraw.Draw(plate).rounded_rectangle(box(0.098, 0.098, 0.902, 0.902), radius=round(0.18 * S), fill=255)
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow.paste((0, 0, 0, 90), (0, round(0.012 * S)), plate)
icon.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(0.012 * S)))
icon.paste(gradient((46, 60, 92), (22, 28, 48)), (0, 0), plate)

draw = ImageDraw.Draw(icon)
# The original, behind.
bubble(draw, 0.20, 0.23, 0.66, 0.52, [(0.27, 0.50), (0.27, 0.60), (0.37, 0.50)], (126, 140, 172, 255))
bars(draw, 0.255, 0.29, [0.30, 0.22], (58, 70, 102, 255))
# The translation, in front.
bubble(draw, 0.335, 0.425, 0.805, 0.725, [(0.63, 0.70), (0.735, 0.70), (0.735, 0.81)], (22, 28, 48, 255))
bubble(draw, 0.35, 0.44, 0.79, 0.71, [(0.64, 0.69), (0.725, 0.69), (0.725, 0.785)], (255, 255, 255, 255))
bars(draw, 0.405, 0.495, [0.33, 0.27, 0.17], (10, 110, 240, 255))

chunks = b""
for kind, size in [("icp4", 16), ("icp5", 32), ("ic11", 32), ("ic12", 64), ("ic07", 128), ("ic13", 256), ("ic08", 256),
                   ("ic14", 512), ("ic09", 512), ("ic10", 1024)]:
    data = io.BytesIO()
    icon.resize((size, size), Image.LANCZOS).save(data, "PNG", optimize=True)
    chunks += kind.encode() + struct.pack(">I", len(data.getvalue()) + 8) + data.getvalue()
with open("Resources/AppIcon.icns", "wb") as file:
    file.write(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)
