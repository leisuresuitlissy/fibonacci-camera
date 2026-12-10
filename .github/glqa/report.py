# Numbers for the QA report: colour left in Grainy Film at Saturation 0, Dream Lens change per Intensity step.
import sys, os, glob
import numpy as np
from PIL import Image
out = sys.argv[1]
lines = []
def chroma(p):
    a = np.asarray(Image.open(p).convert("RGB"), float); c = a.max(2) - a.min(2)
    return c.mean(), np.percentile(c, 99.9), (c > 6).mean() * 100
for p in sorted(glob.glob(os.path.join(out, "compare", "GRAINY_FILM__*")) + glob.glob(os.path.join(out, "saved", "grainy*.jpg"))):
    m, p999, share = chroma(p)
    lines.append(f"chroma {os.path.basename(p)}: mean {m:.2f}, 99.9% {p999:.1f}, pixels over 6: {share:.2f}%")
def load(p): return np.asarray(Image.open(p).convert("RGB"), float)
for kind in ("door", "desk"):
    for suf in (".jpg", "__agsl.png"):
        fs = [os.path.join(out, "compare", f"DREAM_LENS__{kind}__i{i}{suf}") for i in (0, 25, 50, 75, 100)]
        if all(os.path.exists(f) for f in fs):
            src = os.path.join(out, "..", "lab", f"{kind}.png")
            base = load(fs[0])
            d = [np.abs(load(f) - base).mean() for f in fs]
            lines.append(f"Dream {kind} {'GL (QA)' if suf == '.jpg' else 'AGSL (1021 maths)'}: mean change from Intensity 0 at 25/50/75/100: " + ", ".join(f"{x:.1f}" for x in d[1:]))
for p in sorted(glob.glob(os.path.join(out, "shots", "dream-*-viewfinder.png"))):
    a = load(p); lines.append(f"{os.path.basename(p)}: mean {a.mean():.1f}, top 1% {np.percentile(a.mean(2), 99):.1f}")
open(os.path.join(out, "qa-numbers.txt"), "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
