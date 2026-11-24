#!/usr/bin/env python3
"""Builds windows/src/Vinyl.Windows/Vinyl.ico from Resources/AppIcon.icns (macOS: uses sips).
ICO entries are embedded PNGs (supported since Windows Vista)."""
import os, struct, subprocess, sys, tempfile

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = os.path.join(root, "Resources", "AppIcon.icns")
out = os.path.join(root, "windows", "src", "Vinyl.Windows", "Vinyl.ico")
sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]

with tempfile.TemporaryDirectory() as tmp:
    base = os.path.join(tmp, "base.png")
    subprocess.run(["sips", "-s", "format", "png", src, "--out", base], check=True, capture_output=True)
    blobs = []
    for s in sizes:
        p = os.path.join(tmp, f"{s}.png")
        subprocess.run(["sips", "-z", str(s), str(s), base, "--out", p], check=True, capture_output=True)
        blobs.append(open(p, "rb").read())

header = struct.pack("<HHH", 0, 1, len(sizes))
offset = 6 + 16 * len(sizes)
entries, data = b"", b""
for s, blob in zip(sizes, blobs):
    dim = 0 if s >= 256 else s
    entries += struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(blob), offset + len(data))
    data += blob
open(out, "wb").write(header + entries + data)
print(f"wrote {out} ({len(header + entries + data)} bytes)")
