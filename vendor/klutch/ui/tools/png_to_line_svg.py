#!/usr/bin/python3 -s
"""Turn Steam's flat controller art (PNG: dark body, grey lines) into Klutch line art (SVG: light lines only).

Source art: Steam's controller configurator images, e.g.
  ~/.local/share/Steam/steamui/images/controller/controller_config_controller_xboxone.png (1001 x 703)
Valve's artwork: fine inside your own copy of Klutch, don't publish it with the project.

How: every pixel gets a "line" amount from how far its colour is from the body fill toward the line grey (the
soft edges count partly), the picture is enlarged 4x so thin lines trace smoothly, then potrace (or KLUTCH_POTRACE_TOOLBOX=<toolbox> for one
installed in a toolbox) turns the lines into filled vector shapes. The SVG keeps the PNG's coordinates
(viewBox 0 0 <png width> <png height>), so button positions measured on the PNG fit the SVG as they are.

Usage: png_to_line_svg.py <in.png> <out.svg> [line colour]
"""
import os
import re
import subprocess
import sys
import tempfile

from PIL import Image

BODY = (13, 19, 27)      # the body fill in Steam's art
LINE = (103, 112, 123)   # its line grey
SCALE = 4                # enlarge before tracing: smoother curves for 1-2 px lines

src, dst = sys.argv[1], sys.argv[2]
colour = sys.argv[3] if len(sys.argv) > 3 else "#dcdcdc"

im = Image.open(src).convert("RGBA")
w, h = im.size
span = sum(l - b for l, b in zip(LINE, BODY))
cover = Image.new("L", (w, h), 0)
px, out = im.load(), cover.load()
for y in range(h):
    for x in range(w):
        r, g, b, a = px[x, y]
        t = (r + g + b - sum(BODY)) / span                  # 0 = body, 1 = line
        out[x, y] = int(255 * max(0.0, min(1.0, t)) * a / 255)
big = cover.resize((w * SCALE, h * SCALE), Image.LANCZOS)
bitmap = big.point(lambda v: 0 if v >= 110 else 255, "1")   # potrace traces black: lines -> black

with tempfile.TemporaryDirectory() as tmp:
    pbm, svg = os.path.join(tmp, "lines.pbm"), os.path.join(tmp, "lines.svg")
    bitmap.save(pbm)
    run = ["potrace", "-s", "--turdsize", "3", "--alphamax", "1.0", "--opttolerance", "0.3",
           "--resolution", "72", "--color", colour, "-o", svg, pbm]
    box = os.environ.get("KLUTCH_POTRACE_TOOLBOX")   # potrace inside a toolbox (Fedora Atomic): its name
    if box and not os.path.exists("/run/.toolboxenv"):
        run = ["toolbox", "run", "-c", box] + run
    subprocess.run(run, check=True)
    text = open(svg).read()

# potrace sizes the SVG in points at SCALE x the PNG; give it the PNG's own coordinates instead
text = re.sub(r'width="[^"]*" height="[^"]*" viewBox="[^"]*"',
              f'width="{w}" height="{h}" viewBox="0 0 {w * SCALE} {h * SCALE}"', text, count=1)
open(dst, "w").write(text)
print(f"{dst}: {w} x {h}, {text.count('<path')} path(s), {len(text) // 1024} KiB")
