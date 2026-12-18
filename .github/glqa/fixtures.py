# Crooked Light QA: fixtures and render list for the three feedback fixes (Tilt Shift miniature, Dream Lens range,
# Grainy Film black and white). Reuses the GL lab's fixtures, adds a close-up (the desk's jar filling a portrait
# frame), a dim doorway with a bright window, and strong colour patches.
import os, sys, subprocess
from PIL import Image, ImageDraw, ImageFilter
lab = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
subprocess.check_call([sys.executable, os.path.join(here, "..", "gllab", "fixtures.py"), lab])
desk = Image.open(os.path.join(lab, "desk.png")).convert("RGB")
w, h = desk.size
# close-up: the jar fills most of a portrait frame (like a mug at normal close distance), and its landscape twin
mug = desk.crop((int(w * 0.09), 0, int(w * 0.66), h)).resize((1200, 1600), Image.LANCZOS)
mug.save(os.path.join(lab, "mug.png")); mug.transpose(Image.ROTATE_270).save(os.path.join(lab, "mugland.png"))
# doorway: dim room, a lit doorway, a bright window inside it, a dark doorframe on the left
W, H = 1200, 1600
d = Image.new("RGB", (W, H), (38, 34, 40)); dr = ImageDraw.Draw(d)
dr.rectangle([300, 150, 900, 1250], fill=(150, 146, 140))           # lit room beyond
dr.rectangle([420, 420, 780, 760], fill=(250, 250, 248))           # the window
dr.rectangle([595, 420, 605, 760], fill=(40, 40, 44)); dr.rectangle([420, 585, 780, 595], fill=(40, 40, 44))
dr.rectangle([300, 900, 900, 1250], fill=(70, 72, 90))             # tiled floor
for x in range(300, 900, 30): dr.line([(x, 900), (x, 1250)], fill=(40, 40, 50), width=2)
for y in range(900, 1250, 30): dr.line([(300, y), (900, y)], fill=(40, 40, 50), width=2)
dr.rectangle([230, 100, 300, 1600], fill=(20, 18, 20))             # dark doorframe
dr.rectangle([900, 100, 960, 1600], fill=(205, 200, 190))          # pale frame on the right
for y in range(0, H, 40): dr.line([(0, y), (220, y + 20)], fill=(60, 30, 45), width=3)   # patterned wall
d = d.filter(ImageFilter.GaussianBlur(1.2)); d.save(os.path.join(lab, "door.png"))
# strong colour: saturated patches, a gradient, fine lines
c = Image.new("RGB", (1200, 1600), (128, 128, 128)); dr = ImageDraw.Draw(c)
cols = [(230, 20, 30), (20, 200, 40), (30, 60, 230), (250, 220, 0), (240, 0, 200), (0, 210, 220), (255, 120, 0), (120, 0, 255)]
for i, col in enumerate(cols):
    dr.rectangle([(i % 2) * 600, (i // 2) * 300, (i % 2) * 600 + 599, (i // 2) * 300 + 299], fill=col)
for x in range(1200):
    r = int(255 * x / 1199); dr.line([(x, 1200), (x, 1600)], fill=(r, 255 - r, (r * 3) % 256))
for x in range(0, 1200, 12): dr.line([(x, 1200), (x, 1260)], fill=(0, 0, 0), width=2)
c.save(os.path.join(lab, "colour.png"))
L = []
# Tilt Shift: her driveway settings (Intensity 84) on the elevated street; close-ups with a narrow angled slice
for tag, kv in [("def", ""), ("i84", "0=84"), ("i84_narrow", "0=84,2=15"), ("i84_soft", "0=84,4=85"), ("i84_angled", "0=84,3=62,1=45")]:
    L.append(f"TILT_SHIFT__elevated__{tag}|elevated.png|TILT_SHIFT|{kv}")
for f in ("mug", "mugland"):
    for tag, kv in [("i84", "0=84"), ("narrow_angled", "0=84,2=20,3=60"), ("narrow_angled_soft", "0=84,2=20,3=60,4=90"), ("width0", "0=84,2=0")]:
        L.append(f"TILT_SHIFT__{f}__{tag}|{f}.png|TILT_SHIFT|{kv}")
for tag, kv in [("def", ""), ("w0", "2=0"), ("w100", "2=100"), ("f0", "4=0"), ("f100", "4=100"), ("angled", "1=30,3=75")]:
    L.append(f"TILT_SHIFT__detail__{tag}|detail.png|TILT_SHIFT|{kv}")
L.append("TILT_SHIFT__detailland__def|detailland.png|TILT_SHIFT|")
# Dream Lens: Intensity 0 / 25 / 50 / 75 / 100 with Glow and Softness at their defaults
for i in (0, 25, 50, 75, 100):
    L.append(f"DREAM_LENS__door__i{i}|door.png|DREAM_LENS|0={i}")
    L.append(f"DREAM_LENS__desk__i{i}|desk.png|DREAM_LENS|0={i}")
# Grainy Film: Saturation 0 .. 100 at the default Intensity, and Saturation 0 at other Intensities
for s in (0, 10, 25, 50, 75, 100):
    L.append(f"GRAINY_FILM__colour__s{s}|colour.png|GRAINY_FILM|3={s}")
    L.append(f"GRAINY_FILM__elevated__s{s}|elevated.png|GRAINY_FILM|3={s}")
for i in (25, 75, 100):
    L.append(f"GRAINY_FILM__colour__i{i}_s0|colour.png|GRAINY_FILM|0={i},3=0")
# Plastic leaks (19 Dec refinement): the lab's fixed seed gives a warm leak; Leaks 0 / 50 / 100
for lk in (0, 50, 100):
    L.append(f"HOLGA__elevated__leaks{lk}|elevated.png|HOLGA|3={lk}")
    L.append(f"HOLGA__desk__leaks{lk}|desk.png|HOLGA|3={lk}")
open(os.path.join(lab, "spec.txt"), "w").write("\n".join(L) + "\n")
print(len(L), "renders")
