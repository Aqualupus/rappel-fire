# Menu system design (backlog item 17)

Status: agreed, 2026-12-11. All decisions below are the user's.

## Decisions

| Topic | Decision |
|---|---|
| Screens this pass | Title / main menu, pause menu (Esc), incident setup, settings |
| Play structure | Single incidents now; leave room for a fire-season campaign later |
| Title backdrop | Live terrain flyover; the world loads once and is reused for play |
| Settings | Graphics, gameplay, controls, audio |
| Incident setup | Rating + weather day, fire location, resources, seed + start time |
| Look | "Ops-room briefing": dark slate panels, hi-vis orange/yellow accents, condensed type, laid out like a briefing form |
| Title extras | Credits / data sources, How to play, Continue last setup, Version + changelog |
| Changelog | Bundled CHANGELOG.md (back-filled from the v0.1–v0.7 release notes), shown in a scrolling panel |
| Strike time | 09:00–17:00, hourly |
| Title demo fire | One fixed scenic spot, Mt Buller behind |

## Flow

```
 boot ──► Loading (terrain, trees, impostor bake, fire sim)
            │
            ▼
         TITLE  (flyover camera, small demo fire + smoke column)
   ├─ Continue last setup ───────────────┐
   ├─ New incident ──► INCIDENT SETUP ───┤ Start
   ├─ Free play (sandbox) ──────────────►│ sandbox mode, no incident
   ├─ How to play                        │
   ├─ Settings                           ▼
   ├─ Credits                      INCIDENT (existing brief → dispatch → play → result)
   └─ Quit                               │ Esc
                                         ▼
                                   PAUSE MENU
                                   ├─ Resume
                                   ├─ Settings
                                   ├─ How to play
                                   ├─ Restart incident (same setup)
                                   ├─ New incident  ──► INCIDENT SETUP
                                   ├─ Quit to title
                                   └─ Quit to desktop
```

The result panel's existing "Again" / "Keep playing" buttons gain a "Title" button.

## Architecture

- One scene, as now. `main.gd` keeps building the world in `_ready()`; a new `scripts/menu/` folder holds the UI:
  - `menu_root.gd` – a CanvasLayer above the HUD that owns the screen stack (push / pop, Esc = back).
  - `title.gd`, `setup.gd`, `pause.gd`, `settings.gd`, `credits.gd`, `how_to.gd`.
  - `theme.gd` – builds one Godot `Theme` (panels, buttons, tabs, sliders) for the ops-room look so every screen shares it.
  - `settings_store.gd` (autoload) – loads/saves `user://settings.cfg` and applies graphics/audio settings.
- `incident.start(r, s)` becomes `incident.start(cfg: Dictionary)` with keys `rating | day`, `seed`, `site` (or random), `strike_hour`, `heli`, `tankers`. The old signature stays as a wrapper so the test args keep working.
- Title mode = a sandbox state with the HUD and command UI hidden, the camera on a scripted flyover path, the sim running at 1x on a demo fire lit at a fixed, scenic spot (e.g. a ridge with Mt Buller behind).
- Going back to the title resets the fire (`fire.reset_fire`), crew, aircraft and messages, as `incident.start` already does; no scene reload, so no second load wait.
- Debug args bypass the menu: `--incident`, `--sandbox`, `--shot`, `--fpslog`, `--autoplay` boot straight in as they do now.
- Escape: first cancels an active tool (current behaviour), then opens the pause menu. Opening pause stops the sim (`speed_i = 0`) and restores the previous speed on resume.

## Screens

### Title
Left column of buttons on a dark slate strip, the game name in condensed caps with a hi-vis underline, version in the corner. Flyover fills the rest. "Continue last setup" shows a one-line summary underneath, e.g. *High · generated #48213 · 13:00 strike · Helitack + tankers*; hidden on first run.

### Incident setup
Laid out like an incident briefing sheet, with the sand-table map behind it.

```
┌ INCIDENT SETUP ──────────────────────────────┐
│ 1 WEATHER   (•) Generated  [High        ▾]   │
│             ( ) Recorded   [7 Feb 2009  ▾]   │
│                 peak FFDI 74 · Extreme       │
│ 2 STRIKE    (•) Random remote strike         │
│             ( ) Pick on map  [click map]     │
│             Time [13:00 ▾]                   │
│ 3 RESOURCES [x] Helitack 331  [x] Air tankers│
│ 4 SEED      [48213] [dice]   [copy code]     │
│                                              │
│      [ Back ]                  [ START ]     │
└──────────────────────────────────────────────┘
```

- Ratings: Moderate, High, Extreme "(hard)" with the existing warning. Catastrophic stays hidden until ground crews exist.
- Recorded days show their peak FFDI and rating from the weather file.
- Pick on map: click on the sand table; the spot is checked with the same tests as `_pick_site` (burnable fuel, slope ≤ 28°, 700–1500 m, fire can run) and gets a red pin, or a note saying why it's refused. This also covers the debug fire-site picker from the backlog.
- Strike time: 09:00–17:00 in hourly steps. The weather clock currently starts at 11:00 (`Weather.START_HOUR`), so the prerun and weather lookup must start from the chosen hour instead.
- Seed: one number drives the weather (when generated) and the random site. **"Copy code"** puts a short incident code on the clipboard (rating/day, seed, site, time, resources) and the box accepts a pasted code, so a fire can be handed to Shannon to replay.
- The existing brief (insertion point, Dispatch) still follows once the fire is spotted.

### Pause
Centered slate panel, same buttons as the flow chart. The sim and the aircraft freeze (rotors already stop at speed 0).

### Settings (tabs)
Applied live, saved on close.

- **Graphics**
  - Preset: Low / Medium / High / Ultra / Custom.
  - Window mode (windowed, borderless, fullscreen), resolution scale (FSR 1.0 / 2 below 100%), V-sync, fps cap.
  - Shadows: off / near only / 2 cascades / 4 cascades; shadow distance.
  - Tree detail: near-mesh distance (`NEAR_END`), far-card distance (`FAR_END`), tree shadow distance (`SHADOW_END`).
  - Smoke detail, SSAO, glow, anti-aliasing (off / FXAA / MSAA 2x / 4x).
  - High = today's settings.
- **Gameplay**
  - Default sim speed after dispatch.
  - Auto-pause on: crew injured, fire breaches line, pack lost, aircraft stood down.
  - Show crew ghosts through trees; line x-ray through canopy.
  - Camera: rotate / zoom sensitivity, invert tilt, edge pan on/off.
- **Controls**
  - Read-only key map grouped by Camera, Orders, Time, Aircraft. Rebinding later: the keys are hard-coded `KEY_*` checks in `command_ui.gd`, `cam_rig.gd`, `hud.gd`, which would first have to move to the InputMap.
- **Audio**
  - Master, Effects, Radio, Ambient sliders wired to audio buses that exist now, so sound can be dropped in later. A "No sound yet" note until then.

### How to play
Three short pages: *The job* (insert, build line, track dead edge, hold 30 min), *Orders* (keys with one line each), *Reading the fire* (overlays, compass, wind at the fuel).

### Credits
Data: Vicmap Elevation 10 m DEM and DEECA vector data © State of Victoria (DEECA), CC BY 4.0; weather from Open-Meteo / ERA5 (Copernicus), CC BY 4.0. Engine: Godot (MIT). Thanks: Shannon, playtester. Built with Claude Code.

### Version + changelog
Version comes from `application/config/version` in project.godot (bumped at each release). Changelog: a `CHANGELOG.md` in the repo, back-filled from the v0.1–v0.7 release notes and updated with each release, shown in a scrolling panel (the GitHub repo is private, so a link wouldn't open for players).

## Campaign hook (later)
The title's New incident button becomes a choice between *Single incident* and *Fire season*. `incident.start(cfg)` already takes a config, so a season only needs to generate one config per day and carry fatigue/score between them.

## Work order
1. Theme + menu_root + title (flyover, demo fire) + pause. Esc flow, quit to title. **Done 2026-12-11** (scripts/menu/; test args `--menu`, `--pausemenu`, `--menutest`). Title buttons so far: New incident (goes to the existing brief), Free play, Quit.
2. Incident setup with config start, site picking on the map, incident codes, Continue last setup. **Done 2026-12-11**: scripts/menu/setup_screen.gd, `Incident.start_cfg`, codes like `RF-H-48213-13-HT-R` (weather M/H/E or recorded date, seed, hour, H/T/0, R or site in tens of metres), last setup in `user://last_incident.json`. Sim time 0 moved from 11:00 to 06:00 (`Weather.START_HOUR`) so earlier strikes keep times positive; 11:00 stays the default start. Test args `--setup[=code]`.
3. Settings store + graphics/gameplay/audio tabs, controls page. **Done 2026-12-11**: scripts/menu/game_settings.gd (user://settings.cfg, presets Low/Medium/High/Ultra, High = shipped look) + settings_screen.gd. Auto-pause became one switch, "Pause on urgent radio calls" (the level-2 messages: burnover, fire near crew, gear lost); off keeps the old drop to 1x. Test args `--settings[=tab]`, `--settingstest` (title fps per preset: Low 144 / Medium 135 / High 92 / Ultra 64).
4. How to play, credits, version/changelog.
5. fps check: the flyover with a demo fire must not cost more than play does.
