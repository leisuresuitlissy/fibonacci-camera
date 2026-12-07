#!/usr/bin/env python3
"""Camera-screen pairs: Android screenshot | iOS screenshot, scaled to the same height. usage: screens.py A_DIR I_DIR OUT"""
import os, sys
from PIL import Image, ImageDraw, ImageFont
a_dir, i_dir, out = sys.argv[1:4]
os.makedirs(out, exist_ok=True)
try: F = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 30)
except Exception: F = ImageFont.load_default()
for n in sorted(os.listdir(i_dir)):
    if not n.endswith(".png"): continue
    I = Image.open(os.path.join(i_dir, n)).convert("RGB")
    ap = os.path.join(a_dir, n)
    A = Image.open(ap).convert("RGB") if os.path.exists(ap) else None
    # same width for both: screens at the same size in points/dp (Android 411dp and iPhone 402pt wide)
    W = 720
    ims = [(A, "Android 1016 (emulator)"), (I, "iOS (Simulator)")] if A else [(I, "iOS (Simulator)")]
    hs = [int(im.height * W / im.width) for im, _ in ims]
    sheet = Image.new("RGB", (W * len(ims) + 10 * (len(ims) + 1), max(hs) + 60), (60, 60, 60))
    x = 10
    for (im, lab), h in zip(ims, hs):
        sheet.paste(im.resize((W, h), Image.LANCZOS), (x, 55)); ImageDraw.Draw(sheet).text((x, 12), lab, fill=(255, 255, 255), font=F); x += W + 10
    sheet.save(os.path.join(out, n[:-4] + ".jpg"), quality=88)
