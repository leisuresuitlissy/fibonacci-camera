# PROTOTYPE fixtures and render list for the OpenGL vs AGSL comparison (gl-lab.yml).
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

have = set(os.listdir(lab))
photos = [f for f in ["k04.png", "k07.png", "k13.png", "k23.png"] if f in have]
lines = []
for f in ["desk.png", "orient.png"] + photos:
    lines.append(f"HOLGA__{f[:-4]}__def|{f}|HOLGA|")
    lines.append(f"TILT_SHIFT__{f[:-4]}__def|{f}|TILT_SHIFT|")
for tag, kv in [("i100", "0=100"), ("soft100", "2=100"), ("depth0", "4=0"), ("depth100", "4=100"), ("leakcool", "5=2"),
                ("leakmixed", "5=4"), ("leaks100", "3=100"), ("sat0", "6=0"), ("vig100", "8=100")]:
    lines.append(f"HOLGA__desk__{tag}|desk.png|HOLGA|{kv}")
for tag, kv in [("i100", "0=100"), ("i25", "0=25"), ("diag", "3=70"), ("lowband", "1=62"), ("narrowsoft", "2=20,4=100"),
                ("depth100", "7=100"), ("depth0", "7=0"), ("vig100", "8=100")]:
    lines.append(f"TILT_SHIFT__desk__{tag}|desk.png|TILT_SHIFT|{kv}")
for f in ["deskbig.jpg"]:
    lines.append(f"HOLGA__deskbig__def|{f}|HOLGA|")
    lines.append(f"TILT_SHIFT__deskbig__def|{f}|TILT_SHIFT|")
open(os.path.join(lab, "spec.txt"), "w").write("\n".join(lines) + "\n")
print(len(lines), "renders")
