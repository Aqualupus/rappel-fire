# Publishing checklist

Started 2026-12-15. Plan: a free itch.io build early, to find players and testers beyond Shannon; Steam for
the real launch, probably as Early Access. Tick items off here as they're done.

The pitch: a realistic Victorian remote-area rappel crew sim on real terrain and real fire science, checked
by a working rappel firefighter.

## 1. Legal and licences

- [ ] **Open-Meteo.** The ERA5 weather data is CC BY 4.0, but Open-Meteo's free API is for non-commercial use.
      Before selling: take their commercial plan, or confirm the downloaded day files are fine to ship.
- [x] Vicmap DEM and DEECA vector data: CC BY 4.0, commercial use allowed with credit (shown on the title
      screen and in the HUD).
- [x] Credits screen with every data credit and the Godot MIT licence notice (menu step 4).
- [x] "Not affiliated with or endorsed by" note covering the real agencies (CFA, Forest Fire Management
      Victoria) and the PHOENIX fire model; fuel mapping values are our own estimates. (In Credits; worth a
      lawyer's look before selling.)
- [ ] Ship a font we're allowed to bundle: the menus use Bahnschrift via SystemFont, which is Windows-only and
      can't be redistributed (Linux / Steam Deck would fall back to something else).
- [x] Aircraft stay generic: no names, logos or registrations (Kestrel-like colours only).
- [ ] Black Saturday (7 Feb 2009) recorded day: handle with care in game and marketing; decide whether it
      stays in the store pitch.
- [ ] Trademark search on "Rappel: Fireline".
- [ ] Business: ABN; GST question; Steam tax interview and bank details.

## 2. Product

Must have:
- [ ] Sound: fire, wind, rotors, radio chatter, tools, UI. The audio buses and sliders already exist.
- [ ] Release export: install Godot's export templates (download, ask first), export without the console exe.
- [ ] Performance pass and stated min / recommended specs (play dipped into the 20s fps in December).
- [x] Tutorial (v0.9.0).
- [x] How to play, credits, changelog screens (menu step 4).
- [ ] Display options: resolution, fullscreen / windowed, UI scale.
- [ ] Replay loop: fire-season campaign, or scoring with unlocks and difficulty.
- [ ] Known issues: insertion distance from the fire edge; rap machine to bucket machine after insertion;
      crew moving gear packs.
- [ ] Wider bug pass with more testers.

Nice to have:
- [ ] More crews / ground crews and dozers (unhides the Catastrophic rating).
- [ ] Key rebinding (keys move to the InputMap first).
- [ ] Steam achievements (GodotSteam).
- [ ] Steam Deck: controller input, readable UI at 1280x800.

## 3. itch.io (free early build)

- [ ] Page: short description, 5+ screenshots, a GIF or short clip.
- [ ] Upload the zip (or push with butler), free or pay-what-you-want.
- [ ] A way to collect feedback (Discord, a form, or itch comments).

## 4. Steam

- [ ] Steamworks partner account, Steam Direct fee (US$100 per game, recouped after US$1,000 gross),
      tax and bank forms. A game can't release until 30 days after the fee is paid.
- [ ] Store page: capsule art in the required sizes, 5+ screenshots, trailer, short + long description,
      tags, content survey.
- [ ] "Coming soon" page public for at least 2 weeks before release; collect wishlists.
- [ ] Demo (tutorial + one or two incidents) for a Steam Next Fest.
- [ ] Build and page review by Valve (allow about a week).
- [ ] Launch, likely Early Access.

## Order

1. ~~Menu step 4 (how to play, credits with licences)~~ done; the font switch.
2. Licence checks (Open-Meteo, not-affiliated wording).
3. Sound pass.
4. Release export and an fps pass.
5. Free itch.io build.
6. Campaign / replay loop.
7. Steam page, then Next Fest demo, then Early Access.
