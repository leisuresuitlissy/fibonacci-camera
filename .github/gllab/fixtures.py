# Crooked Light GL: fixtures and render list for the OpenGL vs AGSL comparison (gl-lab.yml).
import os, sys, glob, subprocess
from PIL import Image, ImageDraw, ImageFont
lab = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
subprocess.check_call([sys.executable, os.path.join(here, "..", "looklab", "make_desk.py"), os.path.join(lab, "desk.png")])
d = Image.open(os.path.join(lab, "desk.png")).convert("RGB")
d.save(os.path.join(lab, "desk.png"))
d.resize((3200, 2400), Image.LANCZOS).save(os.path.join(lab, "deskbig.jpg"), quality=95)
for f in glob.glob(os.path.join(lab, "k*.png")):
    im = Image.open(f).convert("RGB")
    im = im.resize((im.width * 2, im.height * 2), Image.LANCZOS)
    if im.width < im.height: pass
    im.save(f)
# Orientation and crop chart: portrait 1200 x 1600 like a phone photo, every corner different.
W, H = 1200, 1600
im = Image.new("RGB", (W, H), (128, 128, 128))
dr = ImageDraw.Draw(im)
cols = [(220, 60, 50), (60, 170, 70), (50, 90, 210), (235, 200, 40)]
for i, (x, y) in enumerate([(0, 0), (W // 2, 0), (0, H // 2), (W // 2, H // 2)]):
    dr.rectangle([x, y, x + W // 2 - 1, y + H // 2 - 1], fill=cols[i])
for x in range(0, W, 50): dr.line([(x, 0), (x, H)], fill=(20, 20, 20), width=1)
for y in range(0, H, 50): dr.line([(0, y), (W, y)], fill=(20, 20, 20), width=1)
try: fnt = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 110)
except Exception: fnt = ImageFont.load_default()
dr.polygon([(W // 2, 60), (W // 2 - 120, 260), (W // 2 + 120, 260)], fill=(255, 255, 255))
dr.text((W // 2 - 140, 300), "TOP", fill=(255, 255, 255), font=fnt)
dr.text((40, H // 2 - 60), "L", fill=(255, 255, 255), font=fnt)
dr.text((W - 120, H // 2 - 60), "R", fill=(255, 255, 255), font=fnt)
# skin-ish and neutral patches, and fine detail for blur
for i, c in enumerate([(224, 172, 140), (190, 130, 100), (150, 100, 75), (245, 245, 240), (30, 30, 30)]):
    dr.rectangle([100 + i * 200, H - 330, 260 + i * 200, H - 170], fill=c)
for i in range(0, 400, 8): dr.line([(400 + i, 700), (400 + i, 900)], fill=(255, 255, 255) if i % 16 else (0, 0, 0), width=4)
im.save(os.path.join(lab, "orient.png"))

# An elevated street scene with objects at many distances: what Tilt Shift's miniature effect is for
subprocess.check_call([sys.executable, os.path.join(here, "scene.py"), os.path.join(lab, "elevated.png")])
# Fine detail everywhere (portrait and landscape): Tilt Shift's band, feather and blur radius are measured on it (tilt.py)
subprocess.check_call([sys.executable, os.path.join(here, "detail.py"), os.path.join(lab, "detail.png"), "1200", "1600"])
subprocess.check_call([sys.executable, os.path.join(here, "detail.py"), os.path.join(lab, "detailland.png"), "1600", "1200"])
have = set(os.listdir(lab))
photos = [f for f in ["k04.png", "k23.png"] if f in have]
# Every Look and its controls (slot, label), as ArtMode.controls lists them in the reference build (0.2.85).
LOOKS = {
    "TILT_SHIFT": [0, 1, 2, 3, 4, 8, 7], "HOLGA": [0, 2, 8, 3, 6, 4], "PINHOLE": [0, 1, 8, 4],
    "GRAINY_FILM": [0, 1, 2, 3, 8, 4], "CROSS_PROCESS": [0, 1, 2, 8, 4], "DREAM_LENS": [0, 1, 2, 8, 4],
    "INFRARED": [0, 1, 8, 4], "CYANOTYPE": [0, 1, 2, 8, 4], "BLEACH_BYPASS": [0, 1, 2, 8, 4],
    "KINO": [0, 1, 2, 3, 8, 4], "EXPIRED": [0, 1, 2, 8, 4], "REDSCALE": [0, 1, 2, 8, 4],
    "SOLARISED": [0, 1, 2, 3, 8, 4], "INSTANT": [0, 1, 2, 6, 8, 4],
}
lines = []
for m, slots in LOOKS.items():
    for f in ["desk.png", "orient.png"] + photos:
        lines.append(f"{m}__{f[:-4]}__def|{f}|{m}|")
    for sl in slots:
        for pct in (0, 100):
            lines.append(f"{m}__desk__s{sl}_{pct}|desk.png|{m}|{sl}={pct}")
    lines.append(f"{m}__desk__all100|desk.png|{m}|" + ",".join(f"{sl}=100" for sl in slots))
    if m in ("HOLGA", "TILT_SHIFT"): lines.append(f"{m}__deskbig__def|deskbig.jpg|{m}|")
# Plastic's leak styles (values[5]: 0 off .. 5 random) and Expired's colour shifts
for i, n in enumerate(["off", "warm", "cool", "neutral", "mixed", "random"]):
    lines.append(f"HOLGA__desk__leak_{n}|desk.png|HOLGA|5={i}")
    lines.append(f"HOLGA__k23__leak_{n}_full|k23.png|HOLGA|5={i},3=100" if "k23.png" in have else f"HOLGA__orient__leak_{n}_full|orient.png|HOLGA|5={i},3=100")
for i, n in enumerate(["warm", "magenta", "cool", "random"]):
    lines.append(f"EXPIRED__desk__colour_{n}|desk.png|EXPIRED|5={i}")
# Tilt Shift: an angled, off-centre band (Focus 30%, Angle 75% = +22.5 degrees), narrow and soft, wide and hard
lines.append("TILT_SHIFT__desk__angled_offcentre|desk.png|TILT_SHIFT|1=30,3=75")
lines.append("TILT_SHIFT__orient__angled_offcentre|orient.png|TILT_SHIFT|1=30,3=75")
lines.append("TILT_SHIFT__desk__angled_narrow_soft|desk.png|TILT_SHIFT|1=70,3=20,2=0,4=100")
lines.append("TILT_SHIFT__desk__wide_hard|desk.png|TILT_SHIFT|2=100,4=0,7=100")
for tag, kv in [("def", ""), ("angled_offcentre", "1=62,3=40"), ("narrow_strong", "2=15,7=100"), ("wide_soft", "2=70,4=100"),
                ("intensity100", "0=100"), ("depth25", "7=25")]:
    lines.append(f"TILT_SHIFT__elevated__{tag}|elevated.png|TILT_SHIFT|{kv}")
# Tilt Shift on the detail chart: defaults, then every control at 0 and 100 with the rest at their defaults
lines.append("TILT_SHIFT__detail__def|detail.png|TILT_SHIFT|")
for sl in LOOKS["TILT_SHIFT"]:
    for pct in (0, 100):
        lines.append(f"TILT_SHIFT__detail__s{sl}_{pct}|detail.png|TILT_SHIFT|{sl}={pct}")
lines.append("TILT_SHIFT__detail__angled_offcentre|detail.png|TILT_SHIFT|1=30,3=75")
lines.append("TILT_SHIFT__detailland__def|detailland.png|TILT_SHIFT|")
lines.append("TILT_SHIFT__detailland__angled_offcentre|detailland.png|TILT_SHIFT|1=30,3=75")
for i, n in enumerate(["off", "warm", "cool", "neutral", "mixed", "random"]):
    lines.append(f"HOLGA__elevated__leak_{n}_50|elevated.png|HOLGA|5={i}")
open(os.path.join(lab, "spec.txt"), "w").write("\n".join(lines) + "\n")
# Android 10-12 (no AGSL to compare with): every Look through OpenGL at its defaults and at every control's 100%
lite = [l for l in lines if "__elevated__" in l or "__def|" in l and ("__desk__" in l or "__orient__" in l) or "__all100|" in l or "angled" in l or "leak_" in l and "_full" not in l]
open(os.path.join(lab, "spec-lite.txt"), "w").write("\n".join(lite) + "\n")
print(len(lines), "renders")
