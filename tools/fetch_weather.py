"""Fetch real historical fire weather for the map from the Open-Meteo archive
(ERA5 / ERA5-Land reanalysis, CC BY 4.0, https://open-meteo.com) and write
hourly tables (comma-separated .txt) for scripts/weather.gd.

For each event:
  * hourly temp / RH / wind / direction / gusts at the map centre, adjusted by
    Open-Meteo to H_REF (600 m), for the day before to 3 days after the key day;
  * daily max temp and rain from 1 July, to run the Keetch-Byram drought index
    (Crane 1982 metric form) and the Griffiths (1999) drought factor.
Grass curing has no reanalysis source, so it is estimated from KBDI.

Raw responses are cached in data/weather/raw/, CSVs go to data/weather/.
"""
import datetime as dt
import json
import math
import pathlib
import sys
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
RAW = ROOT / "data" / "weather" / "raw"
OUT = ROOT / "data" / "weather"
LAT, LON, ELEV = -37.15, 146.36, 600   # map centre, at weather.gd H_REF
ANNUAL_RAIN = 900.0                     # mm, mean annual rainfall at ~600 m (Mansfield 700, Buller 1500+)
GUST_FACTOR = 1.5                       # station gust / 10-min mean wind; weather.gd uses it too
API = "https://archive-api.open-meteo.com/v1/archive"

EVENTS = [
    # id, key day (day 1 in the game), title
    ("2006-12-16_great_divide", "2006-12-16", "16 Dec 2006 - Great Divide complex (Mansfield burnover)"),
    ("2009-02-07_black_saturday", "2009-02-07", "7 Feb 2009 - Black Saturday (weather at the map)"),
    ("2013-02-16_tomahawk", "2013-02-16", "16 Feb 2013 - Tomahawk fire"),
    ("2019-12-31_bluff_creek", "2019-12-31", "31 Dec 2019 - Black Summer, Bluff Creek / Mt Lovick"),
    ("2020-01-04_black_summer", "2020-01-04", "4 Jan 2020 - Black Summer extreme day"),
]


def fetch(name, params):
    path = RAW / f"{name}.json"
    if path.exists():
        return json.loads(path.read_text())
    url = API + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": "rappel-fire-weather/1.0"})
    with urllib.request.urlopen(req, timeout=60) as r:
        body = r.read()
    path.write_bytes(body)
    print(f"  {path.name}: {len(body)/1024:.1f} KB")
    return json.loads(body)


def kbdi_series(days, tmax, rain):
    """Keetch-Byram drought index in mm (0-203.2), Crane (1982) metric form."""
    q, run, out = 0.0, 0.0, {}
    for d, t, p in zip(days, tmax, rain):
        p = p or 0.0
        # rain: the first 5.08 mm of each wet spell is intercepted
        if p > 0:
            prev = run
            run += p
            q = max(0.0, q - max(0.0, run - max(prev, 5.08)))
        else:
            run = 0.0
        t = t if t is not None else 15.0
        if t > 6.78:
            et = (203.2 - q) * (0.968 * math.exp(0.0875 * t + 1.5552) - 8.3) * 1e-3 \
                / (1.0 + 10.88 * math.exp(-0.001736 * ANNUAL_RAIN))
            q = min(203.2, q + max(0.0, et))
        out[d] = q
    return out


def drought_factor(kbdi, days, rain, day):
    """Griffiths (1999): limited by the most recent significant rain in the last 20 days."""
    i = days.index(day)
    x = 1.0
    j = i
    while j >= max(0, i - 19):
        # rain event = consecutive wet days; P = total, N = days since its wettest day
        if (rain[j] or 0) > 2.0:
            k, p, wet = j, 0.0, j
            while k >= 0 and (rain[k] or 0) > 0:
                p += rain[k] or 0
                if (rain[k] or 0) > (rain[wet] or 0):
                    wet = k
                k -= 1
            n = i - wet
            if p > 2.0:
                nn = 0.8 ** 1.3 if n == 0 else n ** 1.3
                x = min(x, nn / (nn + p - 2.0))
            j = k
        j -= 1
    x = min(x, 1.0)
    df = 10.5 * (1.0 - math.exp(-(kbdi + 30.0) / 40.0)) * (41.0 * x * x + x) / (40.0 * x * x + x + 1.0)
    return min(df, 10.0)


def ffdi(t, rh, v, d):
    return 2.0 * math.exp(-0.45 + 0.987 * math.log(max(d, 0.1)) - 0.0345 * rh + 0.0338 * t + 0.0234 * min(v, 70.0))


def main():
    RAW.mkdir(parents=True, exist_ok=True)
    only = sys.argv[1:]
    for eid, key, title in EVENTS:
        if only and eid not in only:
            continue
        print(eid)
        k = dt.date.fromisoformat(key)
        h0, h1 = k - dt.timedelta(days=1), k + dt.timedelta(days=3)
        y = k.year if k.month >= 7 else k.year - 1
        d0 = dt.date(y, 7, 1)
        common = {"latitude": LAT, "longitude": LON, "elevation": ELEV, "timezone": "Australia/Melbourne"}
        hourly = fetch(eid + "_hourly", {**common, "start_date": h0.isoformat(), "end_date": h1.isoformat(),
                       "hourly": "temperature_2m,relative_humidity_2m,wind_speed_10m,wind_direction_10m,wind_gusts_10m,precipitation"})
        daily = fetch(eid + "_daily", {**common, "start_date": d0.isoformat(), "end_date": h1.isoformat(),
                      "daily": "temperature_2m_max,precipitation_sum"})
        days = daily["daily"]["time"]
        rain = daily["daily"]["precipitation_sum"]
        kb = kbdi_series(days, daily["daily"]["temperature_2m_max"], rain)
        H = hourly["hourly"]
        rows, peak = [], (0.0, "")
        for i, ts in enumerate(H["time"]):
            t = dt.datetime.fromisoformat(ts)
            day = t.date().isoformat()
            hr = (t.date() - k).days * 24 + t.hour + t.minute / 60.0
            # drought factor uses rain up to the day before (it's computed at 9 am in practice)
            prev = (t.date() - dt.timedelta(days=1)).isoformat()
            dfv = drought_factor(kb[prev], days, rain, prev)
            # recent rain wets the fuel within the day too
            if (H["precipitation"][i] or 0) > 0.5:
                dfv = min(dfv, 4.0)
            # curing: seasonal ramp (70 % on 1 Dec to 95 % by 1 Feb), nudged by soil dryness
            season = (t.date() - dt.date(y, 12, 1)).days / 62.0
            cur = max(50.0, min(100.0, 70.0 + 25.0 * max(0.0, min(1.2, season)) + 0.2 * (kb[prev] - 60.0)))
            temp, rh, wind, wdir = H["temperature_2m"][i], H["relative_humidity_2m"][i], H["wind_speed_10m"][i], H["wind_direction_10m"][i]
            if temp is None:
                continue
            f = ffdi(temp, rh, max(wind, (H['wind_gusts_10m'][i] or 0) / GUST_FACTOR), dfv)
            if f > peak[0]:
                peak = (f, ts)
            rows.append(f"{hr:.2f},{temp:.1f},{rh:.0f},{wind:.1f},{wdir:.0f},{dfv:.2f},{cur:.0f},{H['wind_gusts_10m'][i] or 0:.1f}")
        csv = OUT / f"{eid}.txt"   # .txt: Godot would import a .csv as a translation
        with open(csv, "w", newline="\n") as fo:
            fo.write(f"# title: {title}\n")
            fo.write(f"# date: {key}\n")
            fo.write(f"# source: Open-Meteo historical weather API (ERA5/ERA5-Land reanalysis), CC BY 4.0, at {LAT},{LON} adjusted to {ELEV} m\n")
            fo.write(f"# kbdi: {kb[(k - dt.timedelta(days=1)).isoformat()]:.0f}  curing: estimated from KBDI\n")
            fo.write("# hour (from 00:00 on the date above), temp C, RH %, wind km/h, dir deg from, drought factor, curing %, gust km/h\n")
            fo.write("\n".join(rows) + "\n")
        print(f"  (peak FFDI uses wind = max(mean, gust/{GUST_FACTOR}))")
        print(f"  KBDI {kb[(k - dt.timedelta(days=1)).isoformat()]:.0f}, peak FFDI {peak[0]:.0f} at {peak[1]}")


if __name__ == "__main__":
    main()
