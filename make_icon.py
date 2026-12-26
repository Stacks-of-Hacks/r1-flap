#!/usr/bin/env python3
"""Draw icon.png for the flap creation: the same 12 x 8 pixel bird as the game.

No third-party dependencies (no Pillow): writes the PNG directly with zlib/struct,
so it runs on any python3 (3.9 or newer).
"""
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))

GRID = [
    "...WWWW.....",
    "..WWWWWWW...",
    ".WWWWWWWWW..",
    ".WWWWWWWKWW.",
    ".WWWWWWWWWWB",
    ".WWWWWWWWWWB",
    ".WWWWWWWWWBB",
    "..WWWWWWW...",
]
WING = ["GGG", "GGGG", "GGG"]  # cells at column 1, rows 4..6 (wing resting mid-beat)

WHITE = (255, 255, 255)
BLACK = (0, 0, 0)
ACCENT = (255, 70, 18)
WINGC = (189, 189, 189)

SIZE = 256
CELL = 14
cols = len(GRID[0])
rows = len(GRID)
x0 = (SIZE - cols * CELL) // 2
y0 = (SIZE - rows * CELL) // 2


def _chunk(kind, payload):
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF)


def write_png_rgb(path, size, pixels):
    """pixels: list of rows, each a bytearray of size*3 RGB bytes."""
    raw = b"".join(b"\x00" + bytes(row) for row in pixels)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + _chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
        + _chunk(b"IDAT", zlib.compress(raw, 9))
        + _chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


def main():
    canvas = [bytearray(bytes(BLACK) * SIZE) for _ in range(SIZE)]

    def fill(cx, cy, color):
        # one CELL x CELL square at grid position (cx, cy)
        px = x0 + cx * CELL
        py = y0 + cy * CELL
        if px < 0 or py < 0 or px + CELL > SIZE or py + CELL > SIZE:
            return
        strip = bytes(color) * CELL
        for yy in range(py, py + CELL):
            canvas[yy][px * 3:(px + CELL) * 3] = strip

    for r, row in enumerate(GRID):
        for c, ch in enumerate(row):
            if ch == ".":
                continue
            color = WHITE if ch == "W" else (BLACK if ch == "K" else ACCENT)
            fill(c, r, color)

    for wr, wrow in enumerate(WING):
        for wc, ch in enumerate(wrow):
            if ch != "G":
                continue
            fill(2 + wc, 4 + wr, WINGC)

    write_png_rgb(os.path.join(HERE, "icon.png"), SIZE, canvas)
    print("wrote icon.png")


if __name__ == "__main__":
    main()
