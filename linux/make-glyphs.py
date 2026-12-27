#!/usr/bin/env python3
"""Draws every character of the rain into one tall greyscale picture, one below the other."""
import sys
from PIL import Image, ImageDraw, ImageFont

WIDTH, HEIGHT = 128, 160   # must match src/Glyph.swift
SIZE = 118                 # leaves black around each character, so walls do not look crowded
WIDEST = 92
THICKER = 1                # pixels added around each stroke, as thin ones vanish when small
FONT = "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"
# Simple shapes that stay clear when they are small.
RAIN = "ΓΔΘΛΠΣΦΨΩλπφ" "ИЛЦЧЭЯЬУ" "0123456789" "+=<>/[]*-:~^"

picture = Image.new("L", (WIDTH, HEIGHT * len(RAIN)))
draw = ImageDraw.Draw(picture)
missing = bytes(ImageFont.truetype(FONT, SIZE).getmask("\uffff"))
for i, glyph in enumerate(RAIN):
    font = ImageFont.truetype(FONT, SIZE)
    if bytes(font.getmask(glyph)) == missing:
        sys.exit(f"The font has no {glyph}")
    left, top, right, bottom = draw.textbbox((0, 0), glyph, font=font)
    if right - left > WIDEST:
        font = ImageFont.truetype(FONT, int(SIZE * WIDEST / (right - left)))
        left, top, right, bottom = draw.textbbox((0, 0), glyph, font=font)
    draw.text(((WIDTH - left - right) / 2, HEIGHT * i + (HEIGHT - top - bottom) / 2), glyph, font=font, fill=255,
              stroke_width=THICKER, stroke_fill=255)
picture.save(sys.argv[1])   # .pgm
