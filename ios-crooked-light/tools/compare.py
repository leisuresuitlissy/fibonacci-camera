#!/usr/bin/env python3
"""Side-by-side sheets and numbers: Android 1016 lab renders vs iOS lab renders of the same spec.
usage: compare.py ANDROID_DIR IOS_DIR OUT_DIR
Android: <name>__gl.png (lossless, API 33+) else <name>.jpg. iOS: <name>.png else <name>.jpg."""
import os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont

a_dir, i_dir, out = sys.argv[1:4]
os.makedirs(out, exist_ok=True)
try:
    F = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 28)
    f = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 22)
except Exception:
    F = f = ImageFont.load_default()

def pick(d, name, exts):
    for e in exts:
        p = os.path.join(d, name + e)
        if os.path.exists(p): return p
    return None

names = sorted({n[:-4] for n in os.listdir(i_dir) if n.endswith((".png", ".jpg"))})
rows = []
for n in names:
    ip = pick(i_dir, n, [".png", ".jpg"]); ap = pick(a_dir, n, ["__gl.png", ".jpg"])
    if not ap:
        rows.append((n, None, "no Android render")); continue
    A = Image.open(ap).convert("RGB"); I = Image.open(ip).convert("RGB")
    note = ""
    if A.size != I.size:
        note = f" (sizes differ: Android {A.size} iOS {I.size})"
        I = I.resize(A.size, Image.LANCZOS)
    a = np.asarray(A).astype(np.float32); i = np.asarray(I).astype(np.float32)
    d = np.abs(a - i)
    mse = float(((a - i) ** 2).mean())
    psnr = 99.0 if mse == 0 else 10 * np.log10(255 ** 2 / mse)
    p99 = float(np.percentile(d.max(axis=2), 99))
    mean = [float(x) for x in (a.mean(axis=(0, 1)) - i.mean(axis=(0, 1)))]
    stat = f"mean |diff| {d.mean():.2f}/255 · 99th pct {p99:.0f} · max {d.max():.0f} · PSNR {psnr:.1f} dB · mean RGB shift A-I {mean[0]:+.1f} {mean[1]:+.1f} {mean[2]:+.1f}{note}"
    rows.append((n, stat, None))
    # sheet: Android | iOS | difference x4, each 600 px tall
    h = 600; w = int(A.width * h / A.height)
    dimg = Image.fromarray(np.clip(d * 4, 0, 255).astype(np.uint8))
    sheet = Image.new("RGB", (w * 3 + 40, h + 130), (16, 17, 18))
    dr = ImageDraw.Draw(sheet)
    for k, (im, lab) in enumerate([(A, "Android 1016"), (I, "iOS"), (dimg, "difference x4")]):
        sheet.paste(im.resize((w, h), Image.LANCZOS), (10 + k * (w + 10), 50))
        dr.text((10 + k * (w + 10), 12), lab, fill=(244, 237, 225), font=F)
    dr.text((10, h + 62), n, fill=(233, 182, 91), font=f)
    dr.text((10, h + 94), stat, fill=(170, 166, 158), font=f)
    sheet.save(os.path.join(out, n + ".jpg"), quality=90)
    # full-size crops at the same place (centre), for blur radius / grain scale
    cw, ch = min(700, A.width), min(500, A.height)
    x0, y0 = (A.width - cw) // 2, (A.height - ch) // 2
    crop = Image.new("RGB", (cw * 2 + 10, ch), (16, 17, 18))
    crop.paste(A.crop((x0, y0, x0 + cw, y0 + ch)), (0, 0)); crop.paste(I.crop((x0, y0, x0 + cw, y0 + ch)), (cw + 10, 0))
    crop.save(os.path.join(out, n + "__crop100.png"))
with open(os.path.join(out, "compare.txt"), "w") as fh:
    for n, s, e in rows: fh.write(f"{n}: {s or e}\n")
print(open(os.path.join(out, "compare.txt")).read())
