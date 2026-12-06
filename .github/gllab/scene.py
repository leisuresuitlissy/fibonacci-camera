# (from the Tilt Shift fix work, 5 Dec) # Synthetic elevated scene: street, railway, two car parks, rooftops. Rendered at 2x then downsampled.
import numpy as np, sys
from PIL import Image, ImageDraw
rng = np.random.default_rng(7)
W, H = 1500, 2000; S = 2
w, h = W*S, H*S
CAMH = 30.0; PITCH = np.radians(40.0); fpx = (h/2)/np.tan(np.radians(35))
cx, cy = w/2, h/2
C = np.array([0.0, CAMH, 0.0])
f = np.array([0, -np.sin(PITCH), np.cos(PITCH)]); u = np.array([0, np.cos(PITCH), np.sin(PITCH)]); r = np.array([1.0, 0, 0])

# ---------------- ground (per pixel)
ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
dx = (xs - cx)/fpx; dy = -(ys - cy)/fpx
dirx = f[0] + dx*r[0] + dy*u[0]; diry = f[1] + dy*u[1]; dirz = f[2] + dy*u[2]
t = np.where(diry < -1e-4, -CAMH/np.minimum(diry, -1e-4), 1e4)
X = dirx*t; Z = dirz*t
fw = np.maximum(np.abs(np.gradient(X, axis=1)) + np.abs(np.gradient(X, axis=0)), np.abs(np.gradient(Z, axis=0)) + np.abs(np.gradient(Z, axis=1)))*0.7
def stripe(d, half):  # filtered line coverage, d = distance to line centre (m)
    return np.clip((half - np.abs(d))/np.maximum(fw, 1e-4) + 0.5, 0, 1) * np.clip(2*half/np.maximum(fw, 2*half), 0, 1)**0 * np.minimum(1, 2*half/np.maximum(fw,1e-4))
def vnoise(x, z, s):
    xi, zi = np.floor(x/s), np.floor(z/s); fx, fz = x/s - xi, z/s - zi
    def hsh(a, b): return (np.sin(a*127.1 + b*311.7)*43758.5453) % 1.0
    fx = fx*fx*(3-2*fx); fz = fz*fz*(3-2*fz)
    return (hsh(xi,zi)*(1-fx) + hsh(xi+1,zi)*fx)*(1-fz) + (hsh(xi,zi+1)*(1-fx) + hsh(xi+1,zi+1)*fx)*fz
img = np.zeros((h, w, 3), np.float32)
asph = np.array([0.36, 0.36, 0.37])
n = (vnoise(X, Z, 0.35) - 0.5)*np.clip(1 - fw/0.35, 0, 1)*0.10 + (vnoise(X, Z, 3.0) - 0.5)*0.06
img[:] = asph
img += n[..., None]
def paint(mask, col):
    global img
    img = img*(1 - mask[..., None]) + np.array(col, np.float32)*mask[..., None]
# footpaths / verges
foot = (np.abs(X) > 7.2) & (np.abs(X) < 10.0)
paint(foot.astype(np.float32), (0.62, 0.60, 0.56))
grass = ((X > 10.0) & (X < 12.5)) | ((X > 21.5) & (X < 23.0))
paint(grass.astype(np.float32), (0.33, 0.45, 0.24))
# road kerbs and lane markings
for kx in (-7.1, 7.1): paint(stripe(X - kx, 0.12), (0.85, 0.85, 0.82))
for lx in (-3.5, 3.5):
    dash = ((Z % 9.0) < 3.0).astype(np.float32)
    paint(stripe(X - lx, 0.08)*dash, (0.92, 0.92, 0.9))
paint(stripe(X - 0.15, 0.07), (0.92, 0.78, 0.2)); paint(stripe(X + 0.15, 0.07), (0.92, 0.78, 0.2))
# zebra crossings every 60 m
zeb = ((Z % 60.0) > 30) & ((Z % 60.0) < 33) & (np.abs(X) < 7)
paint(zeb.astype(np.float32)*stripe((X % 1.2) - 0.6, 0.3), (0.9, 0.9, 0.88))
# railway ballast x 12.5..21.5, two tracks
ball = (X > 12.5) & (X < 21.5)
paint(ball.astype(np.float32), (0.47, 0.43, 0.39))
img += (ball*(vnoise(X, Z, 0.15) - 0.5)*np.clip(1 - fw/0.15, 0, 1)*0.12)[..., None]
for tc in (15.0, 19.0):
    sl = stripe((Z % 0.65) - 0.325, 0.11)*(np.abs(X - tc) < 1.3)
    paint(sl, (0.30, 0.24, 0.19))
    for rx in (tc - 0.72, tc + 0.72): paint(stripe(X - rx, 0.05), (0.72, 0.72, 0.74))
# car parks: left x -10..-45, right x 23..60; bay lines across, aisle
def bays(x0, x1):
    m = ((X > x0) & (X < x1)).astype(np.float32)
    return m
for (a, b) in ((-15.5, -10.5), (-23.5, -18.5), (-31.5, -26.5), (-39.5, -34.5), (24.0, 29.0), (32.0, 37.0), (40.0, 45.0), (48.0, 53.0)):
    m = bays(a, b)
    paint(m*stripe((Z % 2.6) - 1.3, 0.06), (0.93, 0.93, 0.9))
    paint(stripe(X - a, 0.06)*((Z % 2.6) < 9), (0.93, 0.93, 0.9))
img = np.clip(img, 0, 1)
# far haze
haze = np.clip((t - 60)/400, 0, 0.35)[..., None]
img = img*(1 - haze) + np.array([0.70, 0.74, 0.80])*haze
sky = diry >= -1e-4
img[sky] = (0.72, 0.80, 0.90)
base = Image.fromarray((img*255).astype(np.uint8))

# ---------------- objects (painter's algorithm)
polys = []  # (depth, pts, colour)
def proj(P):
    d = P - C; zc = d @ f
    return np.stack([cx + fpx*(d @ r)/zc, cy - fpx*(d @ u)/zc], -1), zc
def quad(P, col, outline=None):
    pts, zc = proj(np.array(P))
    if (zc < 1).any(): return
    if pts[:,0].max() < -50 or pts[:,0].min() > w+50 or pts[:,1].max() < -50 or pts[:,1].min() > h+50: return
    # back-face cull via signed area (counter-clockwise in screen = visible)
    a = 0.5*np.sum(pts[:,0]*np.roll(pts[:,1],-1) - np.roll(pts[:,0],-1)*pts[:,1])
    if a >= 0: return
    polys.append((zc.mean(), [tuple(p) for p in pts], col, outline))
def shade(c, k): return tuple(int(min(255, max(0, v*k))) for v in c)
def box(x0, x1, y0, y1, z0, z1, top, side, front=None, back=None, outline=None):
    front = front or side; back = back or side
    V = lambda x, y, z: (x, y, z)
    quad([V(x0,y1,z0), V(x1,y1,z0), V(x1,y1,z1), V(x0,y1,z1)], top, outline)          # top
    quad([V(x0,y0,z0), V(x1,y0,z0), V(x1,y1,z0), V(x0,y1,z0)], front, outline)        # -z face
    quad([V(x1,y0,z1), V(x0,y0,z1), V(x0,y1,z1), V(x1,y1,z1)], back, outline)         # +z face
    quad([V(x0,y0,z1), V(x0,y0,z0), V(x0,y1,z0), V(x0,y1,z1)], side, outline)         # -x face
    quad([V(x1,y0,z0), V(x1,y0,z1), V(x1,y1,z1), V(x1,y1,z0)], shade(side, 0.8), outline)  # +x face
PAL = [(200,30,30),(240,240,240),(30,30,35),(40,70,160),(180,180,185),(220,190,40),(30,110,60),(110,110,115),(230,120,30),(20,140,170)]
WIN = (40, 52, 66)
def car(xc, zc, along_z, col):
    L, Wd = 4.4, 1.8
    if along_z: x0, x1, z0, z1 = xc - Wd/2, xc + Wd/2, zc - L/2, zc + L/2
    else: x0, x1, z0, z1 = xc - L/2, xc + L/2, zc - Wd/2, zc + Wd/2
    box(x0, x1, 0.25, 0.85, z0, z1, shade(col, 1.0), shade(col, 0.75))
    # cabin: inset, dark glass sides, coloured roof
    if along_z: a0, a1, b0, b1 = x0 + 0.12, x1 - 0.12, z0 + 1.1, z1 - 0.9
    else: a0, a1, b0, b1 = x0 + 1.1, x1 - 0.9, z0 + 0.12, z1 - 0.12
    box(a0, a1, 0.85, 1.42, b0, b1, shade(col, 1.12), WIN, WIN, WIN, outline=None)
    # roof edge line (thin lighter border) via slightly smaller roof
    if along_z: quad([(a0+0.1,1.43,b0+0.1),(a1-0.1,1.43,b0+0.1),(a1-0.1,1.43,b1-0.1),(a0+0.1,1.43,b1-0.1)], shade(col, 0.95))
    else: quad([(a0+0.1,1.43,b0+0.1),(a1-0.1,1.43,b0+0.1),(a1-0.1,1.43,b1-0.1),(a0+0.1,1.43,b1-0.1)], shade(col, 0.95))
# parked cars, perpendicular to road, rows every bay of 2.6 m (some empty)
for (a, b) in ((-15.5, -10.5), (-23.5, -18.5), (-31.5, -26.5), (-39.5, -34.5), (24.0, 29.0), (32.0, 37.0), (40.0, 45.0), (48.0, 53.0)):
    for k in range(0, 90):
        z = 3 + k*2.6 + 1.3
        if z > 200 or rng.random() < 0.18: continue
        car((a + b)/2 + rng.normal(0, 0.1), z, False, PAL[rng.integers(len(PAL))])
# moving cars on the road
for lane in (-5.25, -1.75, 1.75, 5.25):
    z = 4 + rng.random()*8
    while z < 230:
        car(lane + rng.normal(0, 0.1), z, True, PAL[rng.integers(len(PAL))]); z += 9 + rng.random()*16
# a train on the far track, carriages with a window band
for k in range(6):
    z0 = 40 + k*21; z1 = z0 + 20
    box(18.5 - 1.4, 18.5 + 1.4, 0.4, 3.8, z0, z1, (150,150,155), (200,200,205))
    for j in range(12):
        zz = z0 + 1 + j*1.55
        quad([(17.09,2.4,zz+1.0),(17.09,2.4,zz),(17.09,3.2,zz),(17.09,3.2,zz+1.0)], (35,45,60))
    box(17.3, 19.7, 3.8, 3.85, z0+0.5, z1-0.5, (110,110,115), (110,110,115))
# trees along the footpaths
for side in (-8.6, 8.6):
    z = 6
    while z < 200:
        cxw, czw, rad = side, z, 2.0
        pts = [(cxw + rad*np.cos(a), 6.0, czw + rad*np.sin(a)) for a in np.linspace(0, 2*np.pi, 12, endpoint=False)[::-1]]
        quad(pts, (40 + int(rng.integers(20)), 95 + int(rng.integers(25)), 45))
        pts2 = [(cxw + 0.5*rad*np.cos(a) - 0.4, 6.3, czw + 0.5*rad*np.sin(a) - 0.4) for a in np.linspace(0, 2*np.pi, 10, endpoint=False)[::-1]]
        quad(pts2, (70, 135, 60))
        z += 14
# buildings: a row at the far end and warehouses on the left, roofs with units
def building(x0, x1, z0, z1, ht, col):
    box(x0, x1, 0, ht, z0, z1, shade(col, 0.85), shade(col, 0.7), shade(col, 0.95))
    # windows on the -z face
    for fl in np.arange(2.0, ht - 1.0, 3.2):
        for wx in np.arange(x0 + 1.0, x1 - 1.0, 2.4):
            quad([(wx, fl, z0 - 0.02), (wx + 1.3, fl, z0 - 0.02), (wx + 1.3, fl + 1.6, z0 - 0.02), (wx, fl + 1.6, z0 - 0.02)][::-1], (50, 62, 78))
    for k in range(int((x1 - x0)*(z1 - z0)/120)):
        ux = x0 + 1 + rng.random()*(x1 - x0 - 4); uz = z0 + 1 + rng.random()*(z1 - z0 - 4)
        box(ux, ux + 2.5, ht, ht + 1.2, uz, uz + 2.0, (190,190,195), (150,150,155))
xs0 = -120
while xs0 < 120:
    wd = 14 + rng.random()*12
    if abs(xs0 + wd/2) > 9: building(xs0, xs0 + wd - 2, 205 + rng.random()*10, 235, 12 + rng.random()*25, PAL[rng.integers(len(PAL))] if rng.random() < 0.3 else (170, 160, 150))
    xs0 += wd
building(-75, -48, 60, 110, 9, (175, 172, 168)); building(-80, -50, 125, 175, 11, (150, 140, 130))
building(62, 90, 70, 120, 10, (160, 165, 170)); building(60, 95, 135, 185, 14, (180, 170, 160))
polys.sort(key=lambda p: -p[0])
d = ImageDraw.Draw(base)
for _, pts, col, ol in polys: d.polygon(pts, fill=col, outline=ol)
base = base.resize((W, H), Image.LANCZOS)
base.save(sys.argv[1])
print('polys', len(polys))
