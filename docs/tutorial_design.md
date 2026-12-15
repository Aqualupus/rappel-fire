# Tutorial: first incident

Agreed 2026-12-15.

| Question | Decision |
|---|---|
| Structure | One guided incident: a fixed Moderate-day fire, start to finish |
| Gating | Each step waits for the player to do it; the sim is held while they act. Skip step / Exit tutorial always available |
| Voice | The crew leader, Mel, on the radio (radio log) plus a tutorial card at the top of the screen |
| First version covers | Camera + map reading, brief + insertion, cut line + dead edge, bucket heli |
| Later | Air tankers, back burns, direct attack, pause/settings tour |

## Scenario

`Tutorial.CFG`: Moderate, seed 5, strike at 09:00 (a cooler morning start), Helitack 331 available but not sent on dispatch (the
player requests it in the heli lesson), air tankers off. It runs as a normal incident, so the same win and
lose rules apply; it doesn't overwrite "Continue last setup".

A suggested insertion point is marked during the brief (upwind of the fire, on workable ground); the
player can pick anywhere the normal rules allow.

## Steps

The script lives in `scripts/tutorial.gd` (`_build_steps`). Each step is data:

| Field | Meaning |
|---|---|
| `id` | Name used by tests and `--tutorial=<id>` to jump in |
| `title`, `body` | The card text; `body` names the keys to press |
| `say` | What Mel says on the radio when the step starts (optional) |
| `hold` | Pause the sim on entry; the speed is restored (at least 5x) when the step is done |
| `next` | Info step: a Next button finishes it |
| `done` | Check run every frame; the step finishes when it returns true |
| `enter` | Optional setup when the step starts (markers, camera) |
| `auto` | Test only (`--tutorialtest`): performs the player's action |

| # | id | Waits for |
|---|---|---|
| 0 | report | The fire report (incident reaches the brief) |
| 1 | welcome | Next |
| 2 | zoom | Mouse wheel zoom, distance changed by 40% |
| 3 | rotate | Q / E or right-drag, 30° of turn |
| 4 | tilt | R / F, 8° of tilt |
| 5 | pan | WASD or middle-drag, the view moved |
| 6 | overlay | An overlay key 1-7 |
| 7 | overlay_off | Back to plain terrain, 0 |
| 8 | readout | Next (cell readout, compass, weather panel) |
| 9 | find_fire | The camera within 1.5 km of the fire and closer than 4 km |
| 10 | size_up | Next (head, flanks, heel; wind and slope) |
| 11 | insert | An insertion point picked |
| 12 | dispatch | Dispatch (Enter) |
| 13 | inbound | The crew on the ground (sim runs) |
| 14 | anchor | Next (anchor point, work from the heel along the flanks) |
| 15 | cut | A cut-line order (L) |
| 16 | cutting | 80 m of line cut (sim runs) |
| 17 | heli | Helitack 331 tasked (X) |
| 18 | heli_drop | First bucket drop (sim runs) |
| 19 | track | A dead-edge order (T) |
| 20 | tracking | 40 m of dead edge tracked (sim runs) |
| 21 | contain | The fire contained (sim runs) |
| 22 | finish | Next (back to the title) |

If the incident is lost at any point the card offers Try again (restarts the tutorial) or Title screen.

## Test args

- `--tutorial[=id]` start the tutorial (optionally at a step; earlier steps are skipped).
- `--tutorialtest` run it with each step's `auto` action, printing every step as it starts and ends.

## Open for Shannon

The radio lines are first drafts in a crew leader's voice; the method (anchor, heel, flanks, dead edge
depth) should be checked against how a rap crew really briefs a new member.
