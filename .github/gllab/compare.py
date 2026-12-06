# Crooked Light GL: OpenGL vs AGSL, same picture and settings (written by MainActivity.labBatch on Android 13+).
# Usage: compare.py <dir with *__agsl.png / *__gl.png> <out dir>
import os, sys, glob
import numpy as np
from PIL import Image, ImageDraw

src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
rows = []
for a in sorted(glob.glob(os.path.join(src, "*__agsl.png"))):
    name = os.path.basename(a)[:-len("__agsl.png")]
    g = os.path.join(src, name + "__gl.png")
    if not os.path.exists(g): rows.append((name, None)); continue
    A = np.asarray(Image.open(a).convert("RGB")).astype(np.int16)
    G = np.asarray(Image.open(g).convert("RGB")).astype(np.int16)
    if A.shape != G.shape: rows.append((name, "size %s vs %s" % (A.shape, G.shape))); continue
    d = np.abs(A - G)
    m = d.max(axis=2)
    mse = float((d.astype(np.float64) ** 2).mean())
    psnr = 99.0 if mse == 0 else 10 * np.log10(255 ** 2 / mse)
    # the frame's outer 3% (where blur reads past the edge) reported apart from the inside
    h, w = m.shape; bw, bh = max(1, w * 3 // 100), max(1, h * 3 // 100)
    inner = m[bh:h - bh, bw:w - bw]
    rows.append((name, dict(mean=float(d.mean()), p99=float(np.percentile(m, 99)), max=int(m.max()),
                            over8=float((m > 8).mean() * 100), inner_max=int(inner.max()), inner_over8=float((inner > 8).mean() * 100), psnr=psnr)))
    # a sheet for every case: AGSL | OpenGL | difference x8
    k = 480 / max(A.shape[1], A.shape[0])
    sz = (int(A.shape[1] * k), int(A.shape[0] * k))
    sheet = Image.new("RGB", (sz[0] * 3 + 20, sz[1] + 28), (20, 20, 20))
    sheet.paste(Image.open(a).convert("RGB").resize(sz), (0, 28))
    sheet.paste(Image.open(g).convert("RGB").resize(sz), (sz[0] + 10, 28))
    sheet.paste(Image.fromarray(np.clip(d * 8, 0, 255).astype(np.uint8)).resize(sz), (sz[0] * 2 + 20, 28))
    ImageDraw.Draw(sheet).text((6, 8), "%s   AGSL (original)  |  OpenGL (GL app)  |  difference x8   PSNR %.1f dB, max %d" % (name, psnr, m.max()), fill=(230, 230, 230))
    sheet.save(os.path.join(out, name + ".jpg"), quality=88)

ok = [r for r in rows if isinstance(r[1], dict)]
with open(os.path.join(out, "metrics.tsv"), "w") as f:
    f.write("case\tPSNR dB\tmean Δ\tp99 Δ\tmax Δ\t% px Δ>8\tinside max Δ\tinside % Δ>8\n")
    for n, r in rows:
        if isinstance(r, dict):
            f.write("%s\t%.1f\t%.2f\t%.0f\t%d\t%.2f\t%d\t%.2f\n" % (n, r["psnr"], r["mean"], r["p99"], r["max"], r["over8"], r["inner_max"], r["inner_over8"]))
        else:
            f.write("%s\tMISSING %s\n" % (n, r))
# verdict per case: "match" = no visible difference (PSNR >= 40 dB and under 0.5% of pixels off by more than 8 levels)
def verdict(r): return "match" if r["psnr"] >= 40 and r["over8"] < 0.5 else ("close" if r["psnr"] >= 32 else "DIFFERENT")
with open(os.path.join(out, "summary.txt"), "w") as f:
    f.write("%d cases compared, %d missing or mismatched sizes\n" % (len(ok), len(rows) - len(ok)))
    for v in ("match", "close", "DIFFERENT"):
        names = [n for n, r in ok if verdict(r) == v]
        f.write("%s: %d\n" % (v, len(names)))
        if v != "match":
            for n in names:
                r = dict(ok)[n]; f.write("  %s  PSNR %.1f  %% Δ>8 %.2f  inside max %d\n" % (n, r["psnr"], r["over8"], r["inner_max"]))
    for n, r in rows:
        if not isinstance(r, dict): f.write("  missing: %s %s\n" % (n, r or ""))
print(open(os.path.join(out, "summary.txt")).read())
