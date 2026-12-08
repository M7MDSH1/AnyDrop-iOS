#!/usr/bin/env python3
"""Draws AnyDrop's app icon from the Android app's launcher icon (ic_launcher_foreground.xml, a
108-unit vector on #111419): a tangerine ring around a tangerine disc with a down arrow cut out.
Standard library only. Usage: python3 scripts/make-icon.py [out.png]"""
import math
import os
import struct
import sys
import zlib

SIZE = 1024
# The part of the vector the icon shows: a little more than Android's 72-unit safe area, because
# iOS rounds the corners itself.
LEFT, SPAN = 15.0, 78.0
SCALE = SIZE / SPAN  # pixels per unit
BACKGROUND = (0x11, 0x14, 0x19)
TANGERINE = (0xFF, 0x6B, 0x35)
CENTER = 54.0
RING_RADIUS, RING_HALF_WIDTH = 29.0, 1.5
DISC_RADIUS = 21.0
ARROW = [(51.5, 44), (56.5, 44), (56.5, 55.2), (60.2, 51.5), (63.7, 55), (54, 64.7),
         (44.3, 55), (47.8, 51.5), (51.5, 55.2)]


def arrow_distance(x, y):
    """Distance to the arrow's outline in units, negative inside."""
    nearest = math.inf
    inside = False
    for (xi, yi), (xj, yj) in zip(ARROW, ARROW[-1:] + ARROW[:-1]):
        ex, ey = xj - xi, yj - yi
        wx, wy = x - xi, y - yi
        t = max(0.0, min(1.0, (wx * ex + wy * ey) / (ex * ex + ey * ey)))
        nearest = min(nearest, (wx - ex * t) ** 2 + (wy - ey * t) ** 2)
        if (yi > y) != (yj > y) and x < xi + ex * (y - yi) / ey:
            inside = not inside
    return -math.sqrt(nearest) if inside else math.sqrt(nearest)


def coverage(distance):
    """How much of a pixel a shape covers, from the distance to its edge (negative inside)."""
    return max(0.0, min(1.0, 0.5 - distance * SCALE))


def tangerine(x, y):
    r = math.hypot(x - CENTER, y - CENTER)
    ring = coverage(abs(r - RING_RADIUS) - RING_HALF_WIDTH)
    disc = coverage(r - DISC_RADIUS)
    if disc > 0 and 43 < x < 65 and 43 < y < 66:
        disc *= 1 - coverage(arrow_distance(x, y))
    return max(ring, disc)


def draw():
    rows = []
    for py in range(SIZE):
        y = LEFT + (py + 0.5) / SCALE
        row = bytearray()
        for px in range(SIZE):
            a = tangerine(LEFT + (px + 0.5) / SCALE, y)
            row += bytes(round(b + (t - b) * a) for b, t in zip(BACKGROUND, TANGERINE))
        rows.append(row)
    return rows


def png(rows):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)  # 8-bit RGB: no alpha, as iOS wants
    pixels = zlib.compress(b"".join(b"\0" + bytes(row) for row in rows), 9)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", pixels) + chunk(b"IEND", b"")


def pixel(rows, ux, uy):
    """The color at a point of the vector, in units."""
    px, py = int((ux - LEFT) * SCALE), int((uy - LEFT) * SCALE)
    return tuple(rows[py][3 * px:3 * px + 3])


if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        root, "AnyDrop", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png")
    rows = draw()
    assert pixel(rows, 54, 50) == BACKGROUND, "the arrow should be cut out of the disc"
    assert pixel(rows, 54, 38) == TANGERINE, "the disc"
    assert pixel(rows, 54, 30) == BACKGROUND, "the gap between disc and ring"
    assert pixel(rows, 54, 25) == TANGERINE, "the ring"
    assert pixel(rows, 16, 16) == BACKGROUND, "the corner"
    with open(out, "wb") as f:
        f.write(png(rows))
    print(out)
