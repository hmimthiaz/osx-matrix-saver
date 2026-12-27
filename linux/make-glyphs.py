#!/usr/bin/env python3
"""Draws every character into one tall greyscale picture, one below the other: first the rain, then those for typing."""
import re
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

WIDTH, HEIGHT = 128, 160   # must match src/Glyph.swift
# The Mac's fonts cannot be shipped. At these sizes and places, these match them. The typing font has no
# medium weight, so its strokes are thickened by a pixel all round.
RAIN_FONT, RAIN_SIZE, RAIN_BASELINE = "/usr/share/fonts/opentype/noto/NotoSansCJK-Medium.ttc", 114, 122
TEXT_FONT, TEXT_SIZE, TEXT_BASELINE = "/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf", 108, 121
CURSOR = (29, 35, 98, 146)
SHOWS = (Path(__file__).parent.parent / "src/Shows.swift").read_text(encoding="utf-8")
rain, text = (re.search(rf'static let {name} = Array\("(.+)"\)', SHOWS).group(1) for name in ("rain", "text"))


def draw(glyph, path, size, baseline, thicker):
    """Drawn at twice the size, then halved, for smooth edges."""
    font = ImageFont.truetype(path, size * 2, index=0)   # 0 is Japanese in the rain's font
    if bytes(font.getmask(glyph)) == bytes(font.getmask("\uffff")):
        sys.exit(f"The font has no {glyph}")
    cell = Image.new("L", (WIDTH * 2, HEIGHT * 2))
    ImageDraw.Draw(cell).text((WIDTH - font.getlength(glyph) / 2, baseline * 2), glyph, font=font, fill=255,
                              anchor="ls", stroke_width=thicker)
    return cell.resize((WIDTH, HEIGHT), Image.BOX)


cells = [draw(glyph, RAIN_FONT, RAIN_SIZE, RAIN_BASELINE, 0) for glyph in rain]
for glyph in text:
    if glyph == "█":
        cells.append(Image.new("L", (WIDTH, HEIGHT)))
        ImageDraw.Draw(cells[-1]).rectangle(CURSOR, fill=255)
    else:
        cells.append(draw(glyph, TEXT_FONT, TEXT_SIZE, TEXT_BASELINE, 2))
picture = Image.new("L", (WIDTH, HEIGHT * len(cells)))
for i, cell in enumerate(cells):
    picture.paste(cell, (0, HEIGHT * i))
picture.save(sys.argv[1])   # .pgm
