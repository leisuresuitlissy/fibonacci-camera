# Crooked Light GL: Tilt Shift, the original (AGSL / TiltFx) against GL on the same picture and settings.
# For every TILT_SHIFT case it measures, along the band's normal: how much fine detail survives (vs the source),
# the blur radius (Gaussian sigma that best explains the output), where blur begins, how it ramps and its maximum,
# plus tone (mean, contrast, saturation) inside and outside the band. Writes tilt-report.txt and sheets.
# Usage: tilt.py <lab dir with sources + spec.txt> <dir with *__agsl.png / *__gl.png> <out dir>
import os, sys, math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SIGMAS = [0, 0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 18, 20, 23, 26, 29, 32, 36, 40, 44, 48, 53, 58, 64, 70]
DEFAULTS = [0.5, 0.5, 0.3, 0.5, 0.5, 0.0, 0.5, 0.5, 0.5]   # TILT_SHIFT defaults (Intensity, Focus, Width, Angle, Feather, -, -, Depth, Vignette)

def band(v, aspect):   # Art.tiltBand + featherLen, frame-height units
    a = (v[3] - 0.5) * math.pi / 2; d = v[1] - 0.5
    cx = 0.5 - math.sin(a) * d / aspect; cy = 0.5 + math.cos(a) * d
    size = 0.02 + 0.22 * v[2] ** 0.75
    nx, ny = -math.sin(a), math.cos(a)
    far = max(abs((sx * aspect - (cx - 0.5) * aspect) * nx + (sy - (cy - 0.5)) * ny) for sx in (-0.5, 0.5) for sy in (-0.5, 0.5))
    feather = max(far - size, 0.05) * (0.22 + 0.5 * math.sqrt(v[4]))
    return a, cx, cy, size, feather, nx, ny

def luma(x): return 0.299 * x[..., 0] + 0.587 * x[..., 1] + 0.114 * x[..., 2]
def sat(x):
    mx, mn = x.max(-1), x.min(-1); return np.where(mx > 1e-3, (mx - mn) / np.maximum(mx, 1e-3), 0)
class Blurs:
    """Gaussian blurs of one image: reflect-padded once, one FFT, any sigma after that"""
    def __init__(self, y, pad=230):
        self.h, self.w, self.p = y.shape[0], y.shape[1], pad
        self.F = np.fft.rfft2(np.pad(y, pad, mode="reflect"))
        H, W = self.h + 2 * pad, self.w + 2 * pad
        self.fy = np.fft.fftfreq(H)[:, None] ** 2; self.fx = np.fft.rfftfreq(W)[None, :] ** 2
        self.shape = (H, W)
    def __call__(self, s):
        if s == 0: return np.fft.irfft2(self.F, s=self.shape)[self.p:self.p + self.h, self.p:self.p + self.w]
        T = np.exp(-2 * np.pi ** 2 * s * s * (self.fy + self.fx))
        return np.fft.irfft2(self.F * T, s=self.shape)[self.p:self.p + self.h, self.p:self.p + self.w].astype(np.float32)
def gblur(y, s): return Blurs(y, pad=int(3 * s) + 2)(s) if s else y
def hp(y): return y - gblur(y, 1.5)

def profile(S, Y, dist, edges, stack):
    """per distance bin: best sigma (after a linear tone fit) and fine-detail retention"""
    res = []
    hs = hp(S); hy = hp(Y)
    for lo, hi in zip(edges[:-1], edges[1:]):
        sel = (dist >= lo) & (dist < hi)
        if sel.sum() < 400: res.append((np.nan, np.nan)); continue
        y = Y[sel]; best = None
        for s, B in stack:
            b = B[sel]; A = np.vstack([b, np.ones_like(b)]).T
            coef, r, *_ = np.linalg.lstsq(A, y, rcond=None)
            e = float(np.mean((A @ coef - y) ** 2))
            if best is None or e < best[1]: best = (s, e)
        ret = float(np.sqrt(np.mean(hy[sel] ** 2) / max(np.mean(hs[sel] ** 2), 1e-6)))
        res.append((best[0], ret))
    return res

def summary(prof, centres):
    sig = np.array([p[0] for p in prof]); ret = np.array([p[1] for p in prof])
    ok = ~np.isnan(sig)
    if not ok.any(): return {}
    smax = np.nanmax(sig)
    def first(th, side):
        idx = [i for i in range(len(centres)) if ok[i] and (centres[i] > 0 if side > 0 else centres[i] < 0)]
        idx = sorted(idx, key=lambda i: abs(centres[i]))
        for i in idx:
            if sig[i] >= th: return abs(centres[i])
        return float("nan")
    inner = [i for i in range(len(centres)) if ok[i] and abs(centres[i]) < 0.02]
    return dict(smax=smax, ret_centre=float(np.nanmean(ret[inner])) if inner else float("nan"),
                start_lo=first(1.0, -1), start_hi=first(1.0, 1), half_lo=first(smax / 2, -1), half_hi=first(smax / 2, 1),
                full_lo=first(smax * 0.9, -1), full_hi=first(smax * 0.9, 1))

def sharp_span(S, Y, dist, sel, step=0.005):
    """where detail retention stays above 0.5: (centre, width) along the normal, frame heights, inside [sel]"""
    hs, hy = hp(S), hp(Y); cs = []
    for lo in np.arange(-0.6, 0.6, step):
        m = sel & (dist >= lo) & (dist < lo + step)
        if m.sum() < 60: continue
        r = math.sqrt(float(np.mean(hy[m] ** 2)) / max(float(np.mean(hs[m] ** 2)), 1e-6))
        if r > 0.5: cs.append(lo + step / 2)
    if not cs: return float("nan"), float("nan")
    return (min(cs) + max(cs)) / 2, max(cs) - min(cs) + step

def tone(X, m):
    if m.sum() < 100: return (float("nan"),) * 3
    y = luma(X)[m] * 255; return float(y.mean()), float(y.std()), float(sat(X)[m].mean())

def main():
    lab, src_dir, out = sys.argv[1], sys.argv[2], sys.argv[3]
    os.makedirs(out, exist_ok=True)
    spec = [l.split("|") for l in open(os.path.join(lab, "spec.txt")).read().splitlines() if l.startswith("TILT_SHIFT__")]
    rep = open(os.path.join(out, "tilt-report.txt"), "w")
    rep.write("Tilt Shift, original (TiltFx/AGSL) vs GL. Distances in frame heights from the band centre line (- = above/left).\n")
    rep.write("sigma = Gaussian blur radius in px of the output; start = where sigma first reaches 1 px; half/full = 50%/90% of max.\n\n")
    for f in spec:
        name, srcf = f[0], f[1]
        a_p, g_p = os.path.join(src_dir, name + "__agsl.png"), os.path.join(src_dir, name + "__gl.png")
        if not (os.path.exists(a_p) and os.path.exists(g_p) and os.path.exists(os.path.join(lab, srcf))): continue
        v = list(DEFAULTS)
        if len(f) > 3 and f[3].strip():
            for kv in f[3].split(","):
                k, x = kv.split("="); v[int(k)] = float(x) / 100
        S8 = np.asarray(Image.open(os.path.join(lab, srcf)).convert("RGB"), np.float32) / 255
        A8 = np.asarray(Image.open(a_p).convert("RGB"), np.float32) / 255
        G8 = np.asarray(Image.open(g_p).convert("RGB"), np.float32) / 255
        if A8.shape != S8.shape: S8 = np.asarray(Image.open(os.path.join(lab, srcf)).convert("RGB").resize((A8.shape[1], A8.shape[0]), Image.LANCZOS), np.float32) / 255
        H, W = A8.shape[:2]; aspect = W / H
        ang, cx, cy, size, feather, nx, ny = band(v, aspect)
        yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
        u, w = (xx + 0.5) / W, (yy + 0.5) / H
        dist = ((u - cx) * aspect) * nx + (w - cy) * ny
        m = 0.03; inner = (xx > W * m) & (xx < W * (1 - m)) & (yy > H * m) & (yy < H * (1 - m))
        distm = np.where(inner, dist, 99)
        S, A, G = luma(S8) * 255, luma(A8) * 255, luma(G8) * 255
        bl = Blurs(S); stack = [(s, bl(s * H / 1600)) for s in SIGMAS]     # sigmas quoted at a 1600 px frame height
        edges = np.arange(-0.80, 0.8001, 0.02); centres = (edges[:-1] + edges[1:]) / 2
        pa, pg = profile(S, A, distm, edges, stack), profile(S, G, distm, edges, stack)
        sa, sg = summary(pa, centres), summary(pg, centres)
        inb = inner & (np.abs(dist) < size * 0.8); outb = inner & (np.abs(dist) > size + feather * 0.6)
        ta, tg = tone(A8, inb), tone(G8, inb); oa, og = tone(A8, outb), tone(G8, outb)
        d = np.abs(A8 - G8).max(-1) * 255
        geo = []
        for side, sel in [("left third", inner & (xx < W / 3)), ("middle", inner & (xx >= W / 3) & (xx < 2 * W / 3)), ("right third", inner & (xx >= 2 * W / 3))]:
            geo.append((side,) + sharp_span(S, A, dist, sel) + sharp_span(S, G, dist, sel))
        rep.write("%s  [band: centre %.3f,%.3f  angle %.1f deg  half-width %.3f  feather %.3f]\n" % (name, cx, cy, math.degrees(ang), size, feather))
        def fmt(s): return "max sigma %5.1f | detail kept at centre %4.2f | blur starts %5.3f / %5.3f | half %5.3f / %5.3f | full %5.3f / %5.3f" % (
            s.get("smax", np.nan), s.get("ret_centre", np.nan), s.get("start_lo", np.nan), s.get("start_hi", np.nan), s.get("half_lo", np.nan), s.get("half_hi", np.nan), s.get("full_lo", np.nan), s.get("full_hi", np.nan))
        rep.write("  sharp band (detail kept > 50%), offset of its centre from the set centre line / width:  " + "  ".join(
            "%s OG %+.3f/%.3f GL %+.3f/%.3f" % g for g in geo) + "\n")
        rep.write("  OG  " + fmt(sa) + "\n  GL  " + fmt(sg) + "\n")
        rep.write("  tone in band   OG mean %.1f contrast %.1f sat %.3f | GL mean %.1f contrast %.1f sat %.3f\n" % (ta + tg))
        rep.write("  tone outside   OG mean %.1f contrast %.1f sat %.3f | GL mean %.1f contrast %.1f sat %.3f\n" % (oa + og))
        rep.write("  pixel diff inside 3%% margin: mean %.2f  p99 %.0f  max %.0f | whole frame max %.0f\n" % (d[inner].mean(), np.percentile(d[inner], 99), d[inner].max(), d.max()))
        rep.write("  sigma by distance (OG/GL): " + " ".join("%+.2f:%s/%s" % (c, ("%g" % p[0]) if not np.isnan(p[0]) else "-", ("%g" % q[0]) if not np.isnan(q[0]) else "-") for c, p, q in zip(centres, pa, pg) if not np.isnan(p[0])) + "\n\n")
        # sheet: OG | GL | diff x8, plus a 1:1 crop across the band's upper edge, plus the sigma curves
        k = 520 / max(W, H); sz = (int(W * k), int(H * k))
        cw = 300; ccy = int((cy - math.cos(ang) * (size + feather * 0.3)) * H); ccx = int(cx * W)
        box = (max(0, ccx - cw // 2), max(0, min(H - cw, ccy - cw // 2)), max(0, ccx - cw // 2) + cw, max(0, min(H - cw, ccy - cw // 2)) + cw)
        sheet = Image.new("RGB", (sz[0] * 3 + 40, sz[1] + cw + 200), (20, 20, 20))
        for i, X in enumerate([A8, G8, np.clip(np.abs(A8 - G8) * 8, 0, 1)]):
            im = Image.fromarray((X * 255).astype(np.uint8)); sheet.paste(im.resize(sz), (i * (sz[0] + 20), 28))
            if i < 2: sheet.paste(im.crop(box), (i * (cw + 20), sz[1] + 40))
        sheet.paste(Image.fromarray((S8 * 255).astype(np.uint8)).crop(box), (2 * (cw + 20), sz[1] + 40))
        dr = ImageDraw.Draw(sheet)
        dr.text((6, 8), "%s   original | GL | difference x8     (below: 1:1 crop at the band's upper edge: original | GL | source)" % name, fill=(230, 230, 230))
        gx, gy, gw, gh = 10, sz[1] + cw + 60, sheet.width - 20, 130
        dr.rectangle([gx, gy, gx + gw, gy + gh], outline=(80, 80, 80))
        smx = max(1, max([p[0] for p in pa + pg if not np.isnan(p[0])] or [1]))
        for prof, col in [(pa, (240, 180, 60)), (pg, (90, 200, 255))]:
            pts = [(gx + (c + 0.8) / 1.6 * gw, gy + gh - p[0] / smx * gh) for c, p in zip(centres, prof) if not np.isnan(p[0])]
            if len(pts) > 1: dr.line(pts, fill=col, width=2)
        dr.text((gx + 4, gy + 4), "blur radius vs distance from band: original (amber), GL (blue); max %.0f px" % smx, fill=(220, 220, 220))
        sheet.save(os.path.join(out, name + ".jpg"), quality=88)
    rep.close()
    print(open(os.path.join(out, "tilt-report.txt")).read())

if __name__ == "__main__":
    main()
