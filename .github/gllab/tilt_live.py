# Crooked Light GL: does the Tilt Shift viewfinder predict the saved photo? For each real Tilt shot (run.sh take()):
# the viewfinder screenshot (cropped to the camera frame) and the saved Tilt copy are each compared with the saved
# unfiltered original, at the same displayed size, along the band's normal (from the SHOT log line's mask).
# Usage: tilt_live.py <out dir of run.sh>   (reads shots/, saved/; writes tilt-live.txt and tilt-live/*.jpg)
import os, sys, re, glob, math, importlib.util
import numpy as np
from PIL import Image, ImageDraw, ImageOps
spec = importlib.util.spec_from_file_location("tilt", os.path.join(os.path.dirname(os.path.abspath(__file__)), "tilt.py"))
T = importlib.util.module_from_spec(spec); spec.loader.exec_module(T)

out = sys.argv[1]
names = ["tilt-focus-on-guide-on", "tilt-focus-on-guide-on-triangle", "tilt-angled-offcentre-guide-off"]
# optional: tilt_live.py <out> <saved subfolder> <shot names...> (the QA build's own shots)
sub = sys.argv[2] if len(sys.argv) > 2 else "saved"
if len(sys.argv) > 3: names = sys.argv[3:]
pairs = []
for t in sorted(glob.glob(os.path.join(out, sub, "FIB_*_tilt-shift.jpg"))):
    o = t.replace("_tilt-shift.jpg", ".jpg")
    if os.path.exists(o): pairs.append((o, t))
os.makedirs(os.path.join(out, "tilt-live"), exist_ok=True)
rep = open(os.path.join(out, "tilt-live.txt"), "w")
rep.write("Tilt Shift: viewfinder vs saved photo, same displayed size (distances in frame heights; sigma as a fraction of frame height x1000)\n\n")
for name, pair in zip(names, pairs):
    log = open(os.path.join(out, "shots", name + "-log.txt"), errors="ignore").read()
    shot = re.findall(r"SHOT .*?mask=([-\d.,E]+) ", log); fr = re.findall(r"FRAME screen ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+)", log)
    if not shot or not fr: rep.write("%s: no SHOT/FRAME log\n\n" % name); continue
    mtype, cx, cy, ang, size, feather, strength = [float(x) for x in shot[-1].split(",")]
    fx, fy, fw, fh = [float(x) for x in fr[-1]]
    vf = Image.open(os.path.join(out, "shots", name + "-viewfinder.png")).convert("RGB").crop((int(fx), int(fy), int(fx + fw), int(fy + fh)))
    W, H = vf.size
    orig = ImageOps.exif_transpose(Image.open(pair[0])).convert("RGB").resize((W, H), Image.LANCZOS)
    tilt = ImageOps.exif_transpose(Image.open(pair[1])).convert("RGB").resize((W, H), Image.LANCZOS)
    S8, V8, P8 = [np.asarray(x, np.float32) / 255 for x in (orig, vf, tilt)]
    S, V, P = T.luma(S8) * 255, T.luma(V8) * 255, T.luma(P8) * 255
    corr = float(np.corrcoef(T.gblur(S, 6).ravel(), T.gblur(V, 6).ravel())[0, 1])
    aspect = W / H
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    u, w = (xx + 0.5) / W, (yy + 0.5) / H
    nx, ny = -math.sin(ang), math.cos(ang)
    dist = ((u - cx) * aspect) * nx + (w - cy) * ny
    # leave out the frame margin and the on-screen controls that sit over the viewfinder (top buttons, zoom pill)
    ok = (xx > W * 0.03) & (xx < W * 0.97) & (yy > max(H * 0.03, 200 - fy)) & (yy < H * 0.97)
    ok &= ~((yy > H * 0.89) & (xx > W * 0.18) & (xx < W * 0.82))
    distm = np.where(ok, dist, 99)
    bl = T.Blurs(S); scale = H / 1600.0
    stack = [(s, bl(s * scale)) for s in T.SIGMAS]
    edges = np.arange(-0.8, 0.8001, 0.02); centres = (edges[:-1] + edges[1:]) / 2
    pv, pp = T.profile(S, V, distm, edges, stack), T.profile(S, P, distm, edges, stack)
    sv, sp = T.summary(pv, centres), T.summary(pp, centres)
    rep.write("%s  [mask centre %.3f,%.3f angle %.1f deg half-width %.3f; frame %dx%d on screen; viewfinder/original alignment r=%.3f]\n" % (name, cx, cy, math.degrees(ang), size, W, H, corr))
    for side, sel in [("left third", ok & (xx < W / 3)), ("middle", ok & (xx >= W / 3) & (xx < 2 * W / 3)), ("right third", ok & (xx >= 2 * W / 3))]:
        a = T.sharp_span(S, V, dist, sel); b = T.sharp_span(S, P, dist, sel)
        rep.write("  sharp band %-11s viewfinder centre %+.3f width %.3f | saved centre %+.3f width %.3f\n" % ((side,) + a + b))
    def fmt(s): return "blur starts %5.3f / %5.3f | half %5.3f / %5.3f | max sigma %4.1f" % (s.get("start_lo", np.nan), s.get("start_hi", np.nan), s.get("half_lo", np.nan), s.get("half_hi", np.nan), s.get("smax", np.nan))
    # direct check, robust to guide lines: per bin, the extra blur one needs to look like the other (+ = viewfinder blurrier)
    blv, blp = T.Blurs(V), T.Blurs(P)
    rel_s = [0, 0.5, 1, 1.5, 2, 3, 4, 6, 8, 11, 15, 20]
    stv = [(x, blv(x * scale)) for x in rel_s]; stp = [(x, blp(x * scale)) for x in rel_s]
    rel = []
    for lo, hi in zip(edges[:-1], edges[1:]):
        sel = (distm >= lo) & (distm < hi)
        if sel.sum() < 400: continue
        best = None
        for x, B in stp:     # blur the saved photo until it looks like the viewfinder
            dd = V[sel] - B[sel]; e = float(np.median(np.abs(dd - np.median(dd))))
            if best is None or e < best[1]: best = (x, e)
        for x, B in stv:     # or the other way round
            dd = P[sel] - B[sel]; e = float(np.median(np.abs(dd - np.median(dd))))
            if e < best[1]: best = (-x, e)
        rel.append(((lo + hi) / 2, best[0]))
    rv = [r for _, r in rel]
    rep.write("  extra blur needed (px at 1600 px height, + = viewfinder blurrier than saved): median %+.1f, 90%% within %.1f | " % (
        float(np.median(rv)), float(np.percentile(np.abs(rv), 90))) + " ".join("%+.2f:%+g" % r for r in rel) + "\n")
    rep.write("  viewfinder " + fmt(sv) + "\n  saved      " + fmt(sp) + "\n")
    rep.write("  sigma by distance (viewfinder/saved): " + " ".join("%+.2f:%g/%g" % (c, p[0], q[0]) for c, p, q in zip(centres, pv, pp) if not (np.isnan(p[0]) or np.isnan(q[0]))) + "\n\n")
    sheet = Image.new("RGB", (W * 2 + 20, H + 30), (20, 20, 20))
    for X0, im in [(0, vf.copy()), (W + 20, tilt.copy())]:   # the set band on each panel: centre line (amber), edges (cyan)
        d = ImageDraw.Draw(im)
        for off, col in [(0, (255, 200, 0)), (-size, (0, 200, 255)), (size, (0, 200, 255))]:
            px = lambda t: ((cx + (off * nx + t * ny) / aspect) * W, (cy + off * ny - t * nx) * H)
            d.line([px(-1.5), px(1.5)], fill=col, width=2)
        sheet.paste(im, (X0, 30))
    d = ImageDraw.Draw(sheet); d.text((6, 8), "%s   viewfinder (screenshot) | saved photo at the same size   amber = band centre, cyan = band edges as set" % name, fill=(230, 230, 230))
    sheet.save(os.path.join(out, "tilt-live", name + ".jpg"), quality=88)
rep.close()
print(open(os.path.join(out, "tilt-live.txt")).read())
