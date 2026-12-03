#!/usr/bin/env python3
"""Finds the text caret in every frame of a Simulator screen recording.

    caretframes.py VIDEO X Y W H [COLOR]

Crops the rectangle (in video pixels) from every frame, finds the column
with the most clearly blue pixels (the caret is the tint colour), and prints each frame's time and that column, so a caret that moves
one character back and returns shows as a short run of different columns."""
import subprocess
import sys

video, x, y, w, h = sys.argv[1], *map(int, sys.argv[2:6])
color = tuple(int(sys.argv[6][i:i + 2], 16) for i in (0, 2, 4)) if len(sys.argv) > 6 else (0, 136, 255)
probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time",
                        "-of", "csv=p=0", video], capture_output=True, text=True).stdout.split()
raw = subprocess.run(["ffmpeg", "-v", "error", "-i", video, "-vf", f"crop={w}:{h}:{x}:{y}", "-fps_mode", "passthrough",
                      "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True).stdout
size = w * h * 3
frames = len(raw) // size
print(f"{frames} frames, {len(probe)} timestamps")
for i in range(frames):
    frame = raw[i * size:(i + 1) * size]
    counts = [0] * w
    for row in range(h):
        base = row * w * 3
        for col in range(w):
            r, g, b = frame[base + col * 3:base + col * 3 + 3]
            if b - r > 100 and b - g > 60:
                counts[col] += 1
    best = max(range(w), key=counts.__getitem__)
    at = probe[i] if i < len(probe) else "?"
    print(f"{at} caret column {best if counts[best] >= h // 3 else 'none'} ({counts[best]})")
