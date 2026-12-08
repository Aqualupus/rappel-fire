"""Rasterise the downloaded vector layers onto the DEM's 10 m grid.

Writes into data/grid/ (all row 0 = north, same W x H as dem.r32):
  evc.u8              index into evc.json (0 = no native vegetation mapped)
  burn_season.u16     season (year) of the most recent fire or burn, 0 = none since 1903
  burn_severity.u8    severity code of that event (see grid.json)
  burn_type.u8        1 = bushfire, 2 = planned burn
  burn_count.u8       number of mapped fires/burns
  tree_density.u8     0 none, 1 sparse, 2 medium, 3 dense
  roads.u8            0 none, else road class code (2 = major ... 9 = trail)
  water.u8            1 = water body, 2 = watercourse
  buildings.json      building points in grid coordinates
plus grid.json (lookup tables) and preview PNGs.
"""
import json, math, os
import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "..", "data")
VEC = os.path.join(DATA, "vector")
OUT = os.path.join(DATA, "grid")

meta = json.load(open(os.path.join(DATA, "dem.json")))
W, H, CELL = meta["width"], meta["height"], meta["cell_m"]
BOX = meta["box"]
LAT0 = (BOX["north"] + BOX["south"]) / 2
LON0 = (BOX["west"] + BOX["east"]) / 2
R = 6378137.0
KX = math.cos(math.radians(LAT0)) * math.pi * R / 180
KY = 111132.954 - 559.822 * math.cos(2 * math.radians(LAT0))
WM = (BOX["east"] - BOX["west"]) * KX
HM = (BOX["north"] - BOX["south"]) * KY

SEVERITY = ["NONE", "BURNT_1", "BURNT_2F", "BURNT_2P", "BURNT_2", "BURNT_3",
            "BURNT_FOREST", "BURNT_UNKNOWN"]
SEVERITY_DESC = {
    "BURNT_1": "crown burnt (high severity)",
    "BURNT_2F": "crown fully scorched",
    "BURNT_2P": "crown partly scorched",
    "BURNT_2": "crown scorched",
    "BURNT_3": "understorey burnt, canopy unburnt (low severity)",
    "BURNT_FOREST": "burnt forest, severity unclassified",
    "BURNT_UNKNOWN": "burnt, severity unknown",
}


def to_px(coords):
    out = []
    for lon, lat, *_ in coords:
        x = ((lon - LON0) * KX + WM / 2) / CELL
        y = (HM / 2 - (lat - LAT0) * KY) / CELL
        out.append((x, y))
    return out


def polygons(geom):
    if geom is None:
        return []
    if geom["type"] == "Polygon":
        return [geom["coordinates"]]
    if geom["type"] == "MultiPolygon":
        return geom["coordinates"]
    return []


def poly_mask(rings):
    """Return (x0, y0, mask) for one polygon with holes, clipped to the grid."""
    ext = to_px(rings[0])
    xs = [p[0] for p in ext]
    ys = [p[1] for p in ext]
    x0, y0 = max(int(min(xs)), 0), max(int(min(ys)), 0)
    x1, y1 = min(int(max(xs)) + 2, W), min(int(max(ys)) + 2, H)
    if x1 <= x0 or y1 <= y0:
        return None
    img = Image.new("L", (x1 - x0, y1 - y0), 0)
    dr = ImageDraw.Draw(img)
    dr.polygon([(x - x0, y - y0) for x, y in ext], fill=1)
    for hole in rings[1:]:
        dr.polygon([(x - x0, y - y0) for x, y in to_px(hole)], fill=0)
    return x0, y0, np.asarray(img, dtype=bool)


def paint(grid, geom, value):
    for rings in polygons(geom):
        r = poly_mask(rings)
        if r is None:
            continue
        x0, y0, m = r
        sub = grid[y0:y0 + m.shape[0], x0:x0 + m.shape[1]]
        sub[m] = value


def load(name):
    return json.load(open(os.path.join(VEC, name + ".geojson")))["features"]


def main():
    os.makedirs(OUT, exist_ok=True)
    tables = {}

    # --- vegetation classes
    evc = np.zeros((H, W), np.uint8)
    feats = load("nv2005_evcbcs")
    names = {}
    for f in feats:
        p = f["properties"]
        names[p["evc"]] = (p["x_evcname"], p.get("x_groupname"), p.get("x_subgroupname"))
    codes = sorted(names)
    idx = {c: i + 1 for i, c in enumerate(codes)}
    for f in sorted(feats, key=lambda f: -(f["properties"].get("areasqm") or 0)):
        paint(evc, f["geometry"], idx[f["properties"]["evc"]])
    tables["evc"] = [None] + [dict(evc=c, name=names[c][0], group=names[c][1],
                                   subgroup=names[c][2]) for c in codes]
    evc.tofile(os.path.join(OUT, "evc.u8"))
    print("evc done; unmapped cells:", f"{(evc == 0).mean():.1%}")

    # --- fire history (oldest first so the newest wins)
    season = np.zeros((H, W), np.uint16)
    sev = np.zeros((H, W), np.uint8)
    btype = np.zeros((H, W), np.uint8)
    count = np.zeros((H, W), np.uint8)
    feats = load("fire_history")
    feats.sort(key=lambda f: (f["properties"]["start_date_int"] or
                              f["properties"]["season"] * 10000))
    for i, f in enumerate(feats):
        p = f["properties"]
        s = SEVERITY.index(p["fire_severity"]) if p["fire_severity"] in SEVERITY else 7
        t = 1 if p["firetype"].lower().startswith("bush") else 2
        for rings in polygons(f["geometry"]):
            r = poly_mask(rings)
            if r is None:
                continue
            x0, y0, m = r
            sl = (slice(y0, y0 + m.shape[0]), slice(x0, x0 + m.shape[1]))
            season[sl][m] = p["season"]
            sev[sl][m] = s
            btype[sl][m] = t
        if i % 5000 == 0:
            print(f"  fire history {i}/{len(feats)}")
    # one fire has several severity polygons: count distinct fires per cell
    by_key = {}
    for f in feats:
        by_key.setdefault(f["properties"]["firekey"], []).append(f)
    for key, fs in by_key.items():
        hit = np.zeros((H, W), bool) if len(fs) > 1 else None
        for f in fs:
            for rings in polygons(f["geometry"]):
                r = poly_mask(rings)
                if r is None:
                    continue
                x0, y0, m = r
                if hit is None:
                    c = count[y0:y0 + m.shape[0], x0:x0 + m.shape[1]]
                    c[m] = np.minimum(c[m].astype(np.int32) + 1, 255)
                else:
                    hit[y0:y0 + m.shape[0], x0:x0 + m.shape[1]] |= m
        if hit is not None:
            count[hit] = np.minimum(count[hit].astype(np.int32) + 1, 255)
    season.tofile(os.path.join(OUT, "burn_season.u16"))
    sev.tofile(os.path.join(OUT, "burn_severity.u8"))
    btype.tofile(os.path.join(OUT, "burn_type.u8"))
    count.tofile(os.path.join(OUT, "burn_count.u8"))
    tables["burn_severity"] = [dict(code=c, desc=SEVERITY_DESC.get(c, "")) for c in SEVERITY]
    tables["burn_type"] = [None, "bushfire", "planned burn"]
    print("fire history done; never burnt since 1903:", f"{(season == 0).mean():.1%}")

    # --- tree density
    td = np.zeros((H, W), np.uint8)
    lv = {"sparse": 1, "medium": 2, "dense": 3}
    feats = load("tree_density")
    for f in sorted(feats, key=lambda f: lv.get(f["properties"]["tree_density"], 0)):
        paint(td, f["geometry"], lv.get(f["properties"]["tree_density"], 0))
    td.tofile(os.path.join(OUT, "tree_density.u8"))
    tables["tree_density"] = ["none", "sparse", "medium", "dense"]

    # --- water
    water = Image.new("L", (W, H), 0)
    dr = ImageDraw.Draw(water)
    for f in load("hy_watercourse"):
        g = f["geometry"]
        lines = [g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]
        wpx = 2 if f["properties"].get("hierarchy") == "M" else 1
        for ln in lines:
            dr.line(to_px(ln), fill=2, width=wpx)
    for f in load("hy_water_area_polygon"):
        for rings in polygons(f["geometry"]):
            dr.polygon(to_px(rings[0]), fill=1)
    np.asarray(water, np.uint8).tofile(os.path.join(OUT, "water.u8"))
    tables["water"] = ["none", "water body", "watercourse"]

    # --- roads, minor classes first so major ones draw on top
    roads = Image.new("L", (W, H), 0)
    dr = ImageDraw.Draw(roads)
    rf = load("tr_road")
    rf.sort(key=lambda f: -(f["properties"].get("class_code") or 9))
    for f in rf:
        g = f["geometry"]
        cc = f["properties"].get("class_code") or 9
        lines = [g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]
        wpx = 2 if cc <= 4 else 1
        for ln in lines:
            dr.line(to_px(ln), fill=cc, width=wpx)
    np.asarray(roads, np.uint8).tofile(os.path.join(OUT, "roads.u8"))
    tables["roads"] = "class_code from Vicmap Transport: 2 highway/arterial .. 5 collector .. 7 minor .. 9 track/trail; 0 none"

    # --- buildings
    b = []
    for f in load("building_point"):
        g = f["geometry"]
        pts = [g["coordinates"]] if g["type"] == "Point" else g["coordinates"]
        for pt in pts:
            (x, y), = to_px([pt])
            if 0 <= x < W and 0 <= y < H:
                b.append(dict(x=round(x, 1), y=round(y, 1),
                              subtype=f["properties"].get("feature_subtype")))
    json.dump(b, open(os.path.join(OUT, "buildings.json"), "w"))

    tables.update(width=W, height=H, cell_m=CELL,
                  attribution="Vegetation, fire history, roads, water, buildings (c) State of Victoria, CC BY 4.0")
    json.dump(tables, open(os.path.join(OUT, "grid.json"), "w"), indent=1)
    previews(evc, season, sev, roads, water, td, b, tables)
    print("done")


def previews(evc, season, sev, roads, water, td, b, tables):
    dem = np.fromfile(os.path.join(DATA, "dem.r32"), "<f4").reshape(H, W)
    gy, gx = np.gradient(dem, CELL)
    slope = np.arctan(np.hypot(gx, gy))
    aspect = np.arctan2(-gx, gy)
    hs = np.clip(np.sin(math.radians(40)) * np.cos(slope) + np.cos(math.radians(40))
                 * np.sin(slope) * np.cos(math.radians(315) - aspect), 0, 1)
    shade = (0.45 + 0.7 * hs)[..., None]
    roads = np.asarray(roads)
    water = np.asarray(water)

    rng = np.random.default_rng(7)
    pal = rng.uniform(0.15, 0.95, (256, 3))
    pal[0] = (0.85, 0.82, 0.6)
    img = pal[evc] * shade
    img[water > 0] = (0.2, 0.45, 0.85)
    img[roads > 0] = (0.95, 0.95, 0.95)
    save(img, "preview_evc.png")
    legend = [(i, t["name"], [int(c * 255) for c in pal[i]])
              for i, t in enumerate(tables["evc"]) if t]
    json.dump(legend, open(os.path.join(OUT, "preview_evc_legend.json"), "w"), indent=1)

    # years since fire as of the 2026/27 season
    yrs = np.where(season > 0, 2027 - season.astype(np.int32), 200)
    t = np.clip(yrs / 90.0, 0, 1)[..., None]
    col = (1 - t) * np.array([0.95, 0.35, 0.1]) + t * np.array([0.15, 0.4, 0.15])
    img = col * shade
    img[water > 0] = (0.2, 0.45, 0.85)
    img[roads > 0] = (0.95, 0.95, 0.95)
    save(img, "preview_time_since_fire.png")


def save(img, name):
    Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)).save(
        os.path.join(OUT, name))


if __name__ == "__main__":
    main()
