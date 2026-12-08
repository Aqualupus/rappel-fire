"""Download Victorian open-data vector layers (CC BY 4.0, (c) State of Victoria)
for the map box from the public GeoServer WFS, with paging. Writes
data/vector/<layer>.geojson in EPSG:4326 (lon, lat).
"""
import json, os, sys, time, urllib.parse, urllib.request

WFS = "https://opendata.maps.vic.gov.au/geoserver/wfs"
BOX = dict(west=146.22, east=146.50, north=-37.04, south=-37.265)
PAGE = 5000

LAYERS = [
    "nv2005_evcbcs",          # vegetation classes (EVC) -> fuel type
    "fire_history",           # every mapped fire / planned burn since 1903
    "fire_history_lastburnt", # most recent burn per area
    "tree_density",           # forest density
    "tr_road",                # roads, fire tracks, trails
    "hy_watercourse",         # creeks and rivers
    "hy_water_area_polygon",  # dams, lakes
    "hy_water_point",         # tanks, small dams
    "building_point",         # assets
    "fmz100_v_zone",          # fire management zones
    "plantation",
]

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "data", "vector")


def fetch(params):
    url = WFS + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": "rappel-fire-data-fetch"})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=300) as r:
                return json.loads(r.read())
        except Exception as e:  # noqa
            if attempt == 4:
                raise
            print("   retry:", e)
            time.sleep(3 * (attempt + 1))


def get_layer(name):
    path = os.path.join(OUT, name + ".geojson")
    if os.path.exists(path):
        print(f"{name}: cached")
        return
    bbox = (f"BBOX(geom,{BOX['west']},{BOX['south']},{BOX['east']},{BOX['north']},"
            f"'EPSG:4326')")
    feats, seen, start, total = [], set(), 0, None
    while True:
        params = dict(service="WFS", version="1.0.0", request="GetFeature",
                      typeName="open-data-platform:" + name,
                      outputFormat="application/json", srsName="EPSG:4326",
                      CQL_FILTER=bbox, maxFeatures=PAGE)
        if start:  # layers without a primary key can't page; they fit in one
            params["startIndex"] = start
        d = fetch(params)
        total = d.get("totalFeatures", total)
        page = d["features"]
        for f in page:
            fid = f.get("id")
            if fid in seen:
                continue
            seen.add(fid)
            feats.append(f)
        print(f"{name}: {len(feats)}/{total}")
        if len(page) < PAGE:
            break
        start += PAGE
    if total not in (None, "unknown") and len(feats) != int(total):
        print(f"  WARNING {name}: got {len(feats)} unique of {total}")
    with open(path, "w") as f:
        json.dump(dict(type="FeatureCollection", features=feats,
                       attribution="(c) State of Victoria, CC BY 4.0",
                       source=WFS, layer=name, box=BOX), f)


def main():
    os.makedirs(OUT, exist_ok=True)
    for name in (sys.argv[1:] or LAYERS):
        get_layer(name)
    for fn in sorted(os.listdir(OUT)):
        print(f"  {fn}: {os.path.getsize(os.path.join(OUT, fn)) / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
