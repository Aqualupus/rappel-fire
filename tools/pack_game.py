"""Pack the grids into GPU-ready RGBA8 rasters the game loads directly.

data/grid/cover.rgba8    R fuel type code, G surface fuel t/ha x10, B road class, A water
data/grid/history.rgba8  R years since last fire (255 = none since 1903), G severity index,
                         B burn count, A tree density | burn type << 4
"""
import json, os
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "..", "data")
GRID = os.path.join(DATA, "grid")

g = json.load(open(os.path.join(GRID, "grid.json")))
ft = json.load(open(os.path.join(DATA, "fuel_types.json")))
W, H = g["width"], g["height"]


def rd(name, dt=np.uint8):
    return np.fromfile(os.path.join(GRID, name), dt).reshape(H, W)


cover = np.stack([rd("fuel_type.u8"), rd("fuel_surface.u8"), rd("roads.u8"), rd("water.u8")], -1)
cover.astype(np.uint8).tofile(os.path.join(GRID, "cover.rgba8"))

season = rd("burn_season.u16", np.uint16).astype(np.int32)
yrs = np.where(season == 0, 255, np.clip(ft["game_season"] - season, 0, 254))
hist = np.stack([yrs, rd("burn_severity.u8"), rd("burn_count.u8"),
                 rd("tree_density.u8") | (rd("burn_type.u8") << 4)], -1)
hist.astype(np.uint8).tofile(os.path.join(GRID, "history.rgba8"))

# fire sim fuel: surface, elevated, bark (t/ha x10) and fuel type code
fuel4 = np.stack([rd("fuel_surface.u8"), rd("fuel_elevated.u8"), rd("fuel_bark.u8"), rd("fuel_type.u8")], -1)
fuel4.astype(np.uint8).tofile(os.path.join(GRID, "fuel.rgba8"))


def blur(a, n=1):
    a = a.astype(np.float32)
    for _ in range(n):
        p = np.pad(a, 1, mode="edge")
        a = (p[:-2, :-2] + p[:-2, 1:-1] + p[:-2, 2:] + p[1:-1, :-2] + p[1:-1, 1:-1]
             + p[1:-1, 2:] + p[2:, :-2] + p[2:, 1:-1] + p[2:, 2:]) / 9.0
    return a


# --- canopy / grass fractions at 10 m (smooth, for ground shading and far-field forest)
CANOPY = {11: .85, 12: .8, 7: .7, 8: .6, 45: .6, 13: .75, 18: .5, 9: .25, 2: .4, 5: .35,
          14: .15, 16: .04, 20: .02, 0: 0}
GRASS = {20: 1.0, 16: 1.0, 9: .7, 2: .4, 18: .45, 8: .35, 7: .25, 5: .2, 14: .2}
fuel = rd("fuel_type.u8")
dens = rd("tree_density.u8")
can = np.zeros((H, W), np.float32)
grs = np.zeros((H, W), np.float32)
for k, v in CANOPY.items():
    can[fuel == k] = v
for k, v in GRASS.items():
    grs[fuel == k] = v
can *= np.array([0.85, 0.6, 1.0, 1.15], np.float32)[dens]
can = np.clip(blur(can, 2), 0, 1)
grs = np.clip(blur(grs, 2), 0, 1)
yrs_f = yrs.astype(np.float32)
recent_sev = np.where((yrs_f < 30) & (np.isin(rd("burn_severity.u8"), [1, 2, 4])),
                      1.0 - yrs_f / 30.0, 0.0)
mask10 = np.stack([can * 255, grs * 255, blur(recent_sev, 1) * 255, np.zeros_like(can)], -1)
np.clip(mask10, 0, 255).astype(np.uint8).tofile(os.path.join(GRID, "mask10.rgba8"))

# --- roads and water drawn from the vectors at 5 m, softened, for smooth edges
import sys
sys.path.insert(0, HERE)
import rasterise as R  # noqa: E402
from PIL import Image, ImageDraw  # noqa: E402

S = 2
roads = Image.new("L", (W * S, H * S), 0)
water = Image.new("L", (W * S, H * S), 0)
dr_r = ImageDraw.Draw(roads)
dr_w = ImageDraw.Draw(water)


def px(coords):
    return [(x * S, y * S) for x, y in R.to_px(coords)]


WIDTH_M = {2: 9, 3: 8, 4: 7, 5: 6, 6: 5, 7: 4.5, 8: 4, 9: 3.5}
for f in R.load("tr_road"):
    g2 = f["geometry"]
    cc = f["properties"].get("class_code") or 9
    lines = [g2["coordinates"]] if g2["type"] == "LineString" else g2["coordinates"]
    w = max(1, round(WIDTH_M.get(cc, 4) / (10 / S)))
    val = 255 if cc <= 5 else 200  # sealed vs gravel
    for ln in lines:
        pts = px(ln)
        dr_r.line(pts, fill=val, width=w, joint="curve")
for f in R.load("hy_watercourse"):
    g2 = f["geometry"]
    lines = [g2["coordinates"]] if g2["type"] == "LineString" else g2["coordinates"]
    w = 2 if f["properties"].get("hierarchy") == "M" else 1
    for ln in lines:
        dr_w.line(px(ln), fill=150, width=w, joint="curve")
for f in R.load("hy_water_area_polygon"):
    for rings in R.polygons(f["geometry"]):
        dr_w.polygon(px(rings[0]), fill=255)
rm = blur(np.asarray(roads), 1)
wm = blur(np.asarray(water), 1)
np.stack([rm, wm], -1).clip(0, 255).astype(np.uint8).tofile(os.path.join(GRID, "lines5.rg8"))
print("packed", W, H, "lines at", W * S, H * S)
