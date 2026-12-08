# Rappel: Fireline

A Victorian bushfire helicopter rappel crew sim in Godot 4.7 (Windows desktop, Forward+).
The map is real terrain, 25 × 25 km around Mt Buller and the Howqua, built from public
Victorian government data. You plan on a sand-table view, then zoom into the same terrain.

Work in progress. So far it has:

- **Terrain:** the 10 m Vicmap elevation model, drawn as a sand table you can zoom all the way into.
- **Forest:** about 620,000 procedural eucalypts and understorey plants, placed from vegetation type, fuel and fire history.
- **Fuel:** a fuel model in the style of PHOENIX, built from vegetation class (EVC) and time since the last fire.
- **Fire spread:** runs on the GPU over the whole 10 m grid.
  - Forest uses McArthur Mk5; grass uses the CSIRO grassland model.
  - Slope, ember spotting, and changes in temperature and humidity with elevation.
- **Fire weather:**
  - Generated Victorian fire days, with a south-westerly change.
  - Five recorded historic days: 2006 Great Divide, Black Saturday 2009, Tomahawk 2013 and two Black Summer days in 2019–20.
- **Display and controls:**
  - Fire overlays, flames, smoke and day/night.
  - Variable sim speed, and lighting fires by clicking or dragging.

## Running it

1. Install [Godot 4.7](https://godotengine.org/) (standard build; no C#).
2. Open `project.godot`, or run `godot --path .`.

The repo includes the processed game data (about 190 MB), so it runs as soon as you clone it.

Main controls:

| Control | Action |
|---|---|
| WASD | pan |
| right-drag, Q/E | rotate |
| mouse wheel | zoom |
| R/F | tilt |
| 0–7 | overlays |
| C | contours |
| G | 1 km grid |
| Space | pause |
| `,` and `.` | slower / faster |
| I | light-fire tool |

## Rebuilding the data

The downloaded source layers (about 200 MB) aren't in the repo. To rebuild them you need Python with
`numpy`, `lerc` and `pillow`, and you run the scripts in this order:

```
python tools/fetch_dem.py       # Vicmap 10 m DEM tiles  -> data/dem.r32
python tools/fetch_vector.py    # EVC, fire history, roads, water... -> data/vector/
python tools/rasterise.py       # vector layers -> data/grid/*.u8
python tools/build_fuel.py      # fuel model -> data/grid/fuel_*.u8
python tools/pack_game.py       # packed grids the game loads
python tools/fetch_weather.py   # recorded fire days -> data/weather/*.txt
```

## Data and credits

- **Elevation, vegetation, fire history, roads, water and buildings:** © State of Victoria (DEECA, DTP), CC BY 4.0.
- **Recorded weather:** [Open-Meteo.com](https://open-meteo.com/) historical weather API (ERA5 / ERA5-Land reanalysis), CC BY 4.0.
  - Reanalysis winds run well below what weather stations record. The game can raise them to match the recorded gusts.
- **Fuel model:** PHOENIX fuel type codes with our own estimates of the fuel parameters. The official PHOENIX FuelTypes table isn't public.
- **Places:** landforms and the road layout are real; towns and assets have invented names.
