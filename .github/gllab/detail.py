# Fine-detail chart for Tilt Shift: broadband detail everywhere, so blur can be measured at any distance from the band.
# 1 px grey noise, colour blocks at 2-16 px, thin lines in both directions, small text, a grey ramp and colour patches.
# Usage: detail.py <out.png> [W H]
import sys, numpy as np
from PIL import Image, ImageDraw
out = sys.argv[1]; W = int(sys.argv[2]) if len(sys.argv) > 2 else 1200; H = int(sys.argv[3]) if len(sys.argv) > 3 else 1600
rng = np.random.default_rng(11)
img = np.zeros((H, W, 3), np.float32)
for s, a in [(1, 0.30), (2, 0.18), (4, 0.16), (8, 0.14), (16, 0.12)]:
    blk = rng.random(((H + s - 1) // s, (W + s - 1) // s, 3 if s >= 4 else 1)).astype(np.float32)
    blk = np.repeat(np.repeat(blk, s, 0), s, 1)[:H, :W]
    img += a * (blk - 0.5)
img = 0.5 + img
yy, xx = np.mgrid[0:H, 0:W]
img *= (0.75 + 0.25 * np.stack([np.sin(xx / W * 3.1), np.cos(yy / H * 2.3), np.sin((xx + yy) / (W + H) * 4.0)], -1))
im = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8))
d = ImageDraw.Draw(im)
for y in range(0, H, 50): d.line([(0, y), (W, y)], fill=(250, 250, 250), width=1)
for x in range(25, W, 50): d.line([(x, 0), (x, H)], fill=(10, 10, 10), width=1)
for y in range(12, H, 100):
    for x in range(8, W - 160, 300): d.text((x, y), "CROOKED LIGHT %d" % y, fill=(255, 255, 255))
for i in range(16):   # grey ramp down the right edge, colour patches down the left
    v = int(i * 255 / 15); y0 = int(H * i / 16); y1 = int(H * (i + 1) / 16)
    d.rectangle([W - 60, y0, W - 1, y1], fill=(v, v, v))
    c = [(220, 60, 50), (60, 180, 70), (50, 90, 210), (230, 200, 60), (200, 150, 120), (120, 80, 60), (240, 240, 240), (20, 20, 20)][i % 8]
    d.rectangle([0, y0, 59, y1], fill=c)
im.save(out)
