"""Fetch Vicmap Elevation 10m DEM tiles (public VaaS tile service, CC BY 4.0) for a
lon/lat box, stitch them and resample onto a uniform metre grid for the game.

Outputs (in data/):
  dem.r32        float32 little-endian heights, row 0 = north edge, W x H
  dem.json       metadata (box, cell size, min/max, attribution)
  dem_hillshade.png  preview

Elevation (c) State of Victoria (DEECA), Vicmap Elevation DEM 10m, CC BY 4.0.
"""
import json, math, os, sys, time, urllib.request
import numpy as np
import lerc
from PIL import Image

URL = ("https://tiles-ap1.arcgis.com/P744lA0wf4LlBZ84/arcgis/rest/services/"
       "Vicmap_10m_DEM/ImageServer/tile/{z}/{row}/{col}")
Z = 14
R = 6378137.0

BOX = dict(west=146.22, east=146.50, north=-37.04, south=-37.265)
CELL = 10.0  # metres

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "..", "data")
CACHE = os.path.join(DATA, "cache", f"z{Z}")


def merc(lon, lat):
    return (math.radians(lon) * R,
            math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) * R)


def tile_of(lon, lat):
    n = 2 ** Z
    x = (lon + 180) / 360 * n
    y = (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n
    return x, y


def get_tile(row, col):
    path = os.path.join(CACHE, f"{row}_{col}.lerc")
    if not os.path.exists(path):
        req = urllib.request.Request(URL.format(z=Z, row=row, col=col),
                                     headers={"User-Agent": "rappel-fire-dem-fetch"})
        for attempt in range(4):
            try:
                with urllib.request.urlopen(req, timeout=30) as r:
                    data = r.read()
                break
            except Exception as e:  # noqa
                if attempt == 3:
                    raise
                time.sleep(2 + attempt * 2)
        with open(path, "wb") as f:
            f.write(data)
        time.sleep(0.05)
    with open(path, "rb") as f:
        res = lerc.decode(f.read())
    arr = res[1]
    return arr[:256, :256].astype(np.float32)


def main():
    os.makedirs(CACHE, exist_ok=True)
    x0, y0 = tile_of(BOX["west"], BOX["north"])
    x1, y1 = tile_of(BOX["east"], BOX["south"])
    c0, c1 = int(x0), int(x1)
    r0, r1 = int(y0), int(y1)
    nt = (c1 - c0 + 1) * (r1 - r0 + 1)
    print(f"tiles cols {c0}-{c1} rows {r0}-{r1}: {nt}")
    mosaic = np.zeros(((r1 - r0 + 1) * 256, (c1 - c0 + 1) * 256), np.float32)
    i = 0
    for row in range(r0, r1 + 1):
        for col in range(c0, c1 + 1):
            t = get_tile(row, col)
            mosaic[(row - r0) * 256:(row - r0 + 1) * 256,
                   (col - c0) * 256:(col - c0 + 1) * 256] = t
            i += 1
            if i % 20 == 0:
                print(f"  {i}/{nt}")

    # Local metre grid centred on the box (equirectangular about centre lat).
    lat0 = (BOX["north"] + BOX["south"]) / 2
    lon0 = (BOX["west"] + BOX["east"]) / 2
    kx = math.cos(math.radians(lat0)) * math.pi * R / 180  # m per deg lon
    ky = 111132.954 - 559.822 * math.cos(2 * math.radians(lat0))  # m per deg lat
    width_m = (BOX["east"] - BOX["west"]) * kx
    height_m = (BOX["north"] - BOX["south"]) * ky
    W = int(width_m // CELL)
    H = int(height_m // CELL)
    print(f"grid {W} x {H} cells ({width_m:.0f} x {height_m:.0f} m)")

    # For every output cell, find its lon/lat, then fractional pixel in mosaic.
    xs = (np.arange(W) + 0.5) * CELL - width_m / 2
    ys = height_m / 2 - (np.arange(H) + 0.5) * CELL
    lon = lon0 + xs / kx
    lat = lat0 + ys / ky
    n = 2 ** Z
    px = ((lon + 180) / 360 * n - c0) * 256 - 0.5
    latr = np.radians(lat)
    py = ((1 - np.arcsinh(np.tan(latr)) / np.pi) / 2 * n - r0) * 256 - 0.5
    PX, PY = np.meshgrid(px, py)
    ix = np.floor(PX).astype(np.int32)
    iy = np.floor(PY).astype(np.int32)
    fx = (PX - ix).astype(np.float32)
    fy = (PY - iy).astype(np.float32)
    a = mosaic[iy, ix]
    b = mosaic[iy, ix + 1]
    c = mosaic[iy + 1, ix]
    d = mosaic[iy + 1, ix + 1]
    dem = (a * (1 - fx) * (1 - fy) + b * fx * (1 - fy)
           + c * (1 - fx) * fy + d * fx * fy).astype("<f4")

    dem.tofile(os.path.join(DATA, "dem.r32"))
    meta = dict(width=W, height=H, cell_m=CELL, box=BOX,
                centre=dict(lon=lon0, lat=lat0),
                min=float(dem.min()), max=float(dem.max()),
                layout="float32 LE, row 0 = north, col 0 = west",
                source="Vicmap Elevation DEM 10m via Vicmap as a Service tiles, zoom 14",
                attribution="Elevation (c) State of Victoria (DEECA), CC BY 4.0")
    with open(os.path.join(DATA, "dem.json"), "w") as f:
        json.dump(meta, f, indent=2)
    print(f"height {meta['min']:.0f} - {meta['max']:.0f} m")

    # Hillshade preview, sun from NW.
    gy, gx = np.gradient(dem, CELL)
    slope = np.arctan(np.hypot(gx, gy))
    aspect = np.arctan2(-gx, gy)
    az, alt = math.radians(315), math.radians(40)
    hs = (np.sin(alt) * np.cos(slope)
          + np.cos(alt) * np.sin(slope) * np.cos(az - aspect))
    t = (dem - dem.min()) / (dem.max() - dem.min())
    base = np.stack([0.35 + 0.45 * t, 0.45 + 0.35 * t, 0.30 + 0.45 * t], -1)
    img = np.clip(base * (0.35 + 0.75 * np.clip(hs, 0, 1))[..., None], 0, 1)
    Image.fromarray((img * 255).astype(np.uint8)).save(
        os.path.join(DATA, "dem_hillshade.png"))
    print("done")


if __name__ == "__main__":
    sys.exit(main())
