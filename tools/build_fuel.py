"""Build the start-of-season fuel grid from vegetation (EVC) + fire history,
using data/fuel_types.json (PHOENIX-style hazard class curves).

Writes data/grid/:
  fuel_type.u8        PHOENIX fuel code per cell
  fuel_surface.u8     surface + near-surface fine fuel, t/ha x10
  fuel_elevated.u8    elevated fuel, t/ha x10
  fuel_bark.u8        bark fuel, t/ha x10
  fuel_stats.json     per-type summary
  preview_fuel.png    total fine fuel load map
"""
import json, math, os
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "..", "data")
GRID = os.path.join(DATA, "grid")


def ls(hc):
    return np.where(hc > 0, -22.17 * hc / (-9.605 + hc), 0.0)


def le(hc):
    return np.where(hc > 0, 11.49 / (1 + 1107.8 * np.exp(-1.78 * hc)), 0.0)


def lb(hc):
    return np.where(hc > 0, 7.431 / (1 + 937.8 * np.exp(-1.905 * hc)), 0.0)


def main():
    ft = json.load(open(os.path.join(DATA, "fuel_types.json")))
    g = json.load(open(os.path.join(GRID, "grid.json")))
    W, H = g["width"], g["height"]

    def rd(name, dt):
        return np.fromfile(os.path.join(GRID, name), dt).reshape(H, W)

    evc_idx = rd("evc.u8", np.uint8)
    season = rd("burn_season.u16", np.uint16)
    roads = rd("roads.u8", np.uint8)
    water = rd("water.u8", np.uint8)

    # EVC index -> fuel code
    lut = np.zeros(256, np.uint8)
    lut[0] = ft["evc_to_fuel"]["none"]
    for i, e in enumerate(g["evc"]):
        if e:
            lut[i] = ft["evc_to_fuel"].get(str(e["evc"]), ft["evc_to_fuel"]["none"])
    fuel = lut[evc_idx]
    fuel[water == 1] = 0

    t = np.where(season > 0, ft["game_season"] - season.astype(np.float32),
                 ft["unburnt_years"]).astype(np.float32)
    t = np.maximum(t, 0.5)

    surf = np.zeros((H, W), np.float32)
    elev = np.zeros((H, W), np.float32)
    bark = np.zeros((H, W), np.float32)
    stats = {}
    for code, p in ft["types"].items():
        m = fuel == int(code)
        if not m.any():
            continue
        tt = t[m]
        hc = lambda r, c, k: r * (1 - np.exp(-k * tt)) + c
        surf[m] = ls(hc(*p["surface"]))
        elev[m] = le(hc(*p["elevated"]))
        bark[m] = lb(hc(*p["bark"]))
        stats[code] = dict(name=p["name"], cells=int(m.sum()),
                           area_km2=round(float(m.sum()) * 1e-4, 1),
                           mean_years_since_fire=round(float(tt.mean()), 1),
                           surface_t_ha=round(float(surf[m].mean()), 1),
                           elevated_t_ha=round(float(elev[m].mean()), 1),
                           bark_t_ha=round(float(bark[m].mean()), 1),
                           equilibrium_surface=round(float(ls(np.array(sum(p["surface"][:2])))), 1))

    # roads strip fuel from the cell
    keep = np.ones(256, np.float32)
    for k, v in ft["roads"].items():
        if k.isdigit():
            keep[int(k)] = v
    f = keep[roads]
    surf *= f
    elev *= f
    fuel[(roads > 0) & (keep[roads] == 0)] = 0
    surf[water == 2] *= 0.5  # creek line: wet, partly bare

    for name, arr in (("fuel_surface.u8", surf), ("fuel_elevated.u8", elev),
                      ("fuel_bark.u8", bark)):
        np.clip(np.round(arr * 10), 0, 255).astype(np.uint8).tofile(os.path.join(GRID, name))
    fuel.tofile(os.path.join(GRID, "fuel_type.u8"))
    json.dump(stats, open(os.path.join(GRID, "fuel_stats.json"), "w"), indent=1)
    for code, s in sorted(stats.items(), key=lambda kv: -kv[1]["cells"]):
        print(f"{code:>3} {s['name'][:38]:38} {s['area_km2']:6.1f} km2  "
              f"yrs {s['mean_years_since_fire']:5.1f}  surf {s['surface_t_ha']:4.1f} "
              f"(eq {s['equilibrium_surface']:4.1f})  elev {s['elevated_t_ha']:4.1f}  bark {s['bark_t_ha']:4.1f}")

    # preview: total fine fuel, hillshaded
    dem = np.fromfile(os.path.join(DATA, "dem.r32"), "<f4").reshape(H, W)
    gy, gx = np.gradient(dem, 10.0)
    slope = np.arctan(np.hypot(gx, gy))
    aspect = np.arctan2(-gx, gy)
    hs = np.clip(math.sin(math.radians(40)) * np.cos(slope) + math.cos(math.radians(40))
                 * np.sin(slope) * np.cos(math.radians(315) - aspect), 0, 1)
    total = surf + elev + bark
    x = np.clip(total / 35.0, 0, 1)
    stops = np.array([[0.93, 0.93, 0.80], [0.98, 0.85, 0.35], [0.95, 0.50, 0.15],
                      [0.75, 0.15, 0.10], [0.35, 0.05, 0.10]])
    pos = x * (len(stops) - 1)
    i0 = np.minimum(pos.astype(int), len(stops) - 2)
    fr = (pos - i0)[..., None]
    col = stops[i0] * (1 - fr) + stops[i0 + 1] * fr
    img = col * (0.5 + 0.6 * hs)[..., None]
    img[water == 1] = (0.2, 0.45, 0.85)
    Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)).save(
        os.path.join(GRID, "preview_fuel.png"))
    print(f"total fine fuel: mean {total.mean():.1f} t/ha, max {total.max():.1f}")


if __name__ == "__main__":
    main()
