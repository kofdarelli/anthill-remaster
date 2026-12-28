# Decisions

When something was unclear, the option closest to the original was taken. Items marked "owner" wait
for the owner (see `PLAN.md`, open questions).

| Date | Topic | Decision |
|---|---|---|
| 2026-12-18 | Source APK | The SK Telecom build supplied by the owner (`original/anthill.apk`, SHA-256 `73591d46...db334611`). Its game data is the same format any store build would have; only the payment parts differ, and those are dropped. |
| 2026-12-18 | Originals | `original/` and `assets_original/` are read-only (files marked read-only by `tools/unpack.py`) and git-ignored with `build/`, so no game file enters the history. |
| 2026-12-18 | Engine | Godot 4.7.2 recommended, as for 9 Heroes (`RECON.md`, section 11). Owner to confirm. |
| 2026-12-18 | XML reading | The level files are not valid XML. The port reads them the way RapidXML (inside boost::property_tree) does: closing-tag names are not checked, missing spaces between attributes are accepted, comments and a BOM before the declaration are skipped, misspelled names (`Inteval`) are ignored just as the original ignores them. |
| 2026-12-18 | Time step | The original advances by the real frame time (`AnthillMainLoop::idle` -> `System::Update(delta)`). The port uses a fixed 1/60 s (the stage rate in every `.bin`), and the oracle is driven with the same step, so both can be compared step by step. |
| 2026-12-18 | Random numbers | The port reimplements `imf::Randomizer` (multiply-with-carry, float32 rounding exactly as the original). Already identical on 9,000 values (`tools/oracle/probe.py`). |
| 2026-12-18 | Oracle Python | Phase 1 ran the 9 Heroes tool environment in place. Since the owner's answer (question 7) the project has its own `.venv` (Python 3.12, unicorn 2.1.4, capstone 5.0.9 from PyPI). Run oracle tools with `.venv/Scripts/python.exe -B`. |
| 2026-12-18 | Tool code | Copied and adapted, not imported across projects: the oracle loader follows 9 Heroes' `tools/oracle/emu.py` (one library at address 0, VFP enabled, a guard that refuses calls stopped by Unicorn's step limit). |
| 2026-12-18 | Services | AdWhirl, Scoreloop, Localytics, Google Play and SKT billing, Game Center, Facebook, rate and "more games" are removed. The Scoreloop secret and billing key in `engine.cfg` are not copied into any project file. |
| 2026-12-18 | Look of new screens | Any screen the port adds (settings, saves, local scores) is built from the game's own art in `menus.bin`/`loader.bin` and its fonts, so it looks like part of the game. |
| 2026-12-18 | Music | Musepack cannot be played by Godot; convert once to Ogg Vorbis from the original files (owner, open question 7). |

## Owner's answers to the Phase 1 questions (2026-12-18)

| # | Topic | Decision |
|---|---|---|
| 1 | map6, levels 30 to 36 | Included as an extra campaign. |
| 2 | Stars and everything that was sold | Earnable by play as in the original, **and** a cheat option in the settings that gives what each purchase gave (star tiers 1 and 2, and anything else the shop unlocked). Off by default, clearly labelled as a cheat. |
| 3 | Infinity mode leaderboard | Replaced by local best scores. |
| 4 | Original bugs | **Fixed** (unlike 9 Heroes). Parity with the original is proven first; each fix is a deliberate deviation listed below with the original behaviour described, and the tests show both behaviours. A fix that changes a level's balance is listed for the owner. |
| 5 | Music | Musepack converted to Ogg Vorbis with the ffmpeg already on this PC. |
| 6 | Start-up logos | Kept. |
| 7 | Tools | Projects stay independent: this project gets its own Python environment with unicorn and capstone from PyPI (and only their own dependencies), in `.venv/` (git-ignored). |
| 8 | Seeing the real game (evidence A) | BlueStacks on this PC, as for 9 Heroes. Not the owner's phone, not any online service. ADB and remote ADB stay off; the APK is installed with BlueStacks' own installer; nothing that buys, signs in, opens a leaderboard or rates is touched; BlueStacks muted; the emulator backup is never touched. If the 2013 32-bit ARM build does not run, fall back to code reading; no other emulators or downloads. Anthill is uninstalled and BlueStacks closed afterwards. |
| 9 | Phone build | Debug key on this PC, like 9 Heroes. Target Android 16 (Galaxy Z Fold 6). Not installed on the phone; the owner decides later. |


### What happened with BlueStacks (2026-12-18)

BlueStacks (MSI App Player 5.21, instance Pie64) was started and reached its home screen, but it runs
with administrator rights: Windows refused to let a normal program stop its process ("Access is denied"),
and the clicks sent to its window had no effect (the Install APK button, the volume button and
the close button all did nothing). Windows blocks input from a normal program into a program running as
administrator, so it could not be driven from here. Anthill was therefore **not installed**, nothing
was recorded, and the evidence for behaviour falls back to the original code run in the oracle (level B)
and code reading (level C), as the owner's rule says. No other emulator was tried and nothing was
downloaded. ADB access and remote ADB access are still "0" in bluestacks.conf, and that file still matches
the 9 Heroes backup byte for byte. BlueStacks booted Android once, which may have written to its own
disk image (Data.vhdx) even though no app was installed; the backup itself was not touched. A
close request was sent to its window; by the end of the session no BlueStacks process was running.


### Converted data stays out of git (2026-12-18)

`data/` is made from the game's own files by the tools (`tools/convert_xml.py` and the converters that
follow). It is the game's content in another format, so like `assets_original/` it is git-ignored and
rebuilt on each machine; only the tools that make it are committed.

### Level 20's stray `<` (checked 2026-12-18)

`LevelData/level20.xml` line 44 reads `<<Wave Time="40">`. This looked fatal for an XML parser, but
RapidXML (as built into the original) allows `<` inside an element name, so it reads an element named
`<Wave`. Checked in the oracle (evidence B): level 20 loads, and `LevelDefinition::GetSpawnObject` runs
77 times for menu.xml + level20.xml = 15 + 62, every spawn object in both files, so that wave is used.
The converter now reads element names the same way. Not a bug for the player; nothing to fix.

## Start-up and online services (2026-12-18)

- Logos: the owner asked to keep "Image & Form and Thumbstar". This build's `Menus/logos.bin` holds Image & Form and
  the Nordic Game Program logo; there is no Thumbstar art in the files (`splash.png` is a store splash). The port
  shows the build's two logos as the original does. Open question for the owner.
- The rate prompt (RatingCounter, a store link) never appears: the oracle's boot dumps seed it off, the port has none.
- Scoreloop (the leaderboard) and Facebook buttons stay as drawn and reach nothing; the best scores are kept locally
  (`user://progress.json`) and feed the won screen's stars. Nothing in the port signs in or uses the network.
- The menu world (the creeps walking behind the menus) is drawn without its creeps until spitters, bombers and
  firebeetles are ported.

## Level menus and the draw harness (2026-12-18)

- A level is run by one class, `game/flow/level_run.gd` (LevelRun.step: touches, World::Input, the simulation, the
  drawing), used by both the window (`main.gd`) and the draw-list tests, so what is compared is what is played.
- While the pause menu is open the port skips Simulator::Update; the original runs it with a zero time. The oracle's
  frames after Continue (403 to 440) are equal, so nothing observable differs; revisit if a system turns out to
  act on a zero-time update.
- `tools/oracle/draw_frames.py --name NAME --taps F:item,...` taps menu items in the oracle (Began at F, Ended at
  F + 2) and writes the taps next to the dumps, so the port replays the same input.

## Cheats and local best scores (2026-12-18)

- The shop's two star packs (the upgrades menu's Buy stars: "20 stars", "45 stars", a native store dialog in the
  original) are cheat switches, free and off by default (`SaveData.cheats`, `bonus_stars()`); stars won by play are
  unchanged. Scoreloop's button opens the best score of each won level, kept locally. Both screens
  (`game/flow/extra_screens.gd`) are the original's rate dialog (`menu_rate`: panel, title, text, two choice buttons,
  Back) with its studio photo and button icons hidden, so they look like the game's own screens.
- The upgrades menu's Buy stars button opens them (the campaign menu's Upgrades button opens the upgrades menu, as
  in the original); its star count adds `bonus_stars()`, as SessionSystem::GetBonusStars did for bought packs.
- Restyled (2026-12-18) in the game's own art rather than as text: each pack is a row ("20 stars:  On") with its
  switch drawn as the upgrades menu's skill button (the "+" while off, a bought upgrade's gold star while on, grown
  while pressed), and "Extra stars: N" with the upgrades menu's star. Best scores: a row per won level, name, the
  stars its best score earned (the ones still to earn dimmed) and the score; Previous / Next turn pages of eight.

## Upgrades menu (2026-12-18)

- Ported as the original runs it (`game/flow/upgrade_screen.gd`), opened after a won level and from the campaign
  menu's Upgrades button. Its two native message boxes (first-visit help, "skip upgrades?") are platform dialogs,
  not the game's drawing; the port leaves them out for now (Stage 3 could show the help text in a game-styled box).
- Upgrades bought change the unit definitions a level is made with (`Upgrades.apply`, as UpdateOverrides); the
  oracle checks run with none bought, so they are unchanged. Effects on units the port does not run yet (spitter,
  bomber, grenade explosions) are stored and wait for those units.

## HD art (2026-12-18)

- **A layer, not a change.** HD pictures are swapped in where textures load (`Atlas.texture`), reporting the
  original's size, so the draw lists (paths, rects, order) are the same in both modes and the oracle checks need no
  HD case. Default on for play, off under `-s` test scripts; `ANTHILL_HD` overrides; F2 switches while playing.
- **4x, but 2x for the two big sheets** (ingame and levels, about 1800 px square): 4x would be 53 million pixels each.
  2x is close to a 1440p window's own resolution (the 960 x 640 game at 2.25x); at 4K sprites are enlarged a little.
  Everything else is 4x (about 4K). All with mipmaps: 0.36 GiB.
- **Plain PNG, not packed.** Loading takes about 0.4 s per big sheet, once; 9 Heroes' BC7 packing can be added if
  memory or load time matter (phone build).
- **The same Real-ESRGAN copy as 9 Heroes**, referenced by path (`ESRGAN`), nothing installed. The recipe is 9 Heroes'
  (copied into `tools/hd/`), with these changes for Anthill's art: fonts are pictures, not two-tone lettering; the
  backdrops use the texture model only and no detail boost; tiled pieces wrap only along the axes they repeat in.
- **Window stretch** (`canvas_items`, aspect kept): needed for HD to show at all in a larger window; at 960 x 640
  nothing changes. Widescreen and layout stay for later.

## Reviewing the HD assets (2026-12-19)

- **Every unit checked, by numbers and by eye** (owner: "have the AI check the photos after we upscale them, and
  manually fix what needs fixing", all assets). `tools/hd/review.py` measures each of the 1708 frames, glyphs and loose
  pictures against its original (colour shift, difference, structure, halos, black fringes, bleed, the pixel grid, the
  dither checker, broken strokes, sharpness, banding, tile seams) and ranks them; contact sheets of every unit
  (original | HD) were then looked at, the flagged ones zoomed. Calibrated against a plain bicubic enlargement, so a
  flag means "worse than a plain resample", not just "different".
- **Fixes are rules, not pictures.** `tools/hd/overrides/settings.json` (per picture or per frame / glyph), always
  applied by `upscale.py`; `LOG.md` beside it says what was wrong and which before / after crop shows it. The HD
  pictures and the crops come from the game's art, so they stay out of git like `assets_hd/` (the project's rule);
  a hand fix would be a scripted edit (`edit()`), remade from the original on every run.
- **Lightest fix first**: model and settings, then smoothing the 4-bit dither before the models, a clamp, a colour
  match, and only then a clean resample (panel border pieces, one silver star). Nothing needed hand-painting.
- **The black-line clamp is on for all transparent art.** The main fault was opaque black lines the line model draws
  where light art meets a soft dark shadow (every white font glyph, the panel's edge, legs, stars). Each HD pixel,
  laid over black and over white, is kept within what the original shows within one pixel; this is a property the
  original must have, so it applies everywhere rather than to a list (it changed faces and outlines of the other
  sprites only slightly, checked on the crops).
- **Dither smoothing where the dither showed**: backdrops, the level sheet, the panel middle, dirt sprites, flat
  yellow icons. A bilateral filter (colour reach 20 to 28) before the models; `check.py` then measures "detail kept"
  against the smoothed original there (the dither is not detail to keep), "close to the original" still against the
  real one.
- **Left as they are** (looked at, not faults): thin map-font glyphs, flat round buttons, dithered shading on shiny
  shells, the aphids, the panel's bottom step (in the original), see `LOG.md`.

## Widescreen (2026-12-18)

- **Drawing only.** The original's camera clamps a 480 x 320 view to the level, and the camera is part of the
  simulation (its shake draws from the shared randomizer, touches map through it). Making the camera's view wider would
  change both, so the view, its clamps and the draw lists stay the original's; the Painter draws the same list into a
  wider viewport (Godot's `expand` stretch aspect) with the picture centred, and the extra area is filled by the same
  world ops reaching further. Proven by `tools/check_wide.sh` (level 0 from the touches through a wide window's mapping:
  MATCH) and every Stage 1 check (widescreen off: unchanged).
- **Beyond the level's edges** the level's own art continues (the tiled backdrop, the ground, the parallax foliage the
  level art already places outside the level rect); no darkening or extra art was needed for level 0 and the menu world.
- **HUD pinned by position**, not by item names: the draw list carries the menu's batch name but not its items, so each
  quad of the toolbar, tutorial panel and ui_top goes to the side its centre stands on (thresholds in `Wide.hud_side`,
  from the original's layout: wave bar left, food in the middle, buy buttons right). The tutorial's message is kept
  centred as one block (a typed message would otherwise jump sides while it grows).
- **Pinned buttons' touches**: a finger that comes down on a pinned button where it is drawn is moved back by that
  button's shift for the whole touch, so the original's hit test sees it on the button. A world point that ends up
  under a pinned HUD item in the wide layout can only be reached by panning (as under the HUD in the original).
- **Menus are not stretched or re-laid out**: panels keep their size and stay centred (the original has an iPad layout
  for 4:3 in its scene files, but using it would change the draw lists and the hit areas).
- **On for play, off in tests**, `ANTHILL_WIDE` overrides, F3 toggles; the window's stretch mode stays `canvas_items` in
  `project.godot` (aspect `keep`), the `expand` aspect is set at run time, so with widescreen off nothing differs.

## PC controls and settings (2026-12-19)

- **One settings menu, the original's.** The owner asked that no new settings menu be made: the PC settings are pages
  (tabs Game, Picture, Keys in the title row) of the original's Options menu, drawn in its fonts and with its slider art as
  switches; the original page is kept as it is and equal to the oracle's draw lists.
- **Reset progress's Yes / No box** is native in the original; the port draws it with the game's dialog art (`menu_rate`,
  as the cheats and best scores) over the options menu. It resets levels, scores and upgrades; the cheats (the store's
  star packs) and the PC settings stay.
- **Input as touches or as the original's own calls.** Keys and the other mouse buttons never change the simulation's
  rules: camera moves go through the camera calls a finger's slide or pinch makes and count towards the tutorial's
  scroll / zoom totals; buying, the pop-up's choices, Delete, deselection, Next and pause call what the buttons call,
  under the same conditions. Clicking a trail to select it is a held finger (the release put off until the hold selects),
  so recorded touches still replay the same game.
- **Defaults**: W A S D and arrows pan, + / - and the wheel zoom, 1-4 buy, Delete deletes, P and Esc pause, Enter and
  Space confirm, Esc and Backspace go back, F2 HD, F3 widescreen, F11 and Alt+Enter fullscreen; edge scrolling off, key
  hints on, window 1440 x 960, VSync on, no frame-rate cap. A rebound key taken by another action of an overlapping
  group (game, menu, both) swaps with it.
- **Tutorial texts** that say "tap" or "slide your finger" are reworded for PC play with the current keys; the original
  texts stay in `data/text/en.json` and decide the typing time, so the tutorial's timing is the original's.
- **The main menu's Exit** (hidden in the store builds) quits the game on the PC.
- **The controls guide** is the game's dialog with General Hardass, shown once before the first Play and from
  Options > Keys, rather than a tutorial step (a new step would change the tutorial's state machine).
- **Choices are round buttons, not text** (owner, 2026-12-19: "make Got it and Change keys real buttons"). The rate
  dialog's own choice art (a star and a no-entry sign) does not fit these choices, so each is a round button put
  together from the original's pieces: the menus' glass icons where one fits (Options for Change keys, Exit's cross for
  No) and otherwise the in-game empty glass with an in-game glyph (the Yes button's tick, the won menu's Continue and
  Play Again arrows), in the original's layouts for those pieces. Placed in the panel's bottom corners, as the won menu
  places Play Again and Continue. The guide drops the dialog's Back (Got it does the same); hover is a PC addition
  (the ring at 0.7), the keyboard's highlight is the original's active look instead of the gold label.

- **Sound has its own randomizer.** The original's `PlayCue` picks a sample (a death cry, a crunch, a pitch) with the
  shared MathTools randomizer, the one the simulation uses; the oracle's silent PlayCue draws nothing, and the port's
  simulation is checked against the oracle. `Sound` draws from its own `Randomizer`, so the cues played and their
  frames are the original's (game/tests/sounds.gd) but which sample of a cue plays can differ, and playing a sound
  never changes a game.
- **Effects from the .wav files.** The cue table names `.caf` files that are empty in the APK; the `.wav` file of the
  same name is played (`tools/convert_sounds.py` -> `data/sound/`).

- **Moved carries every finger down.** The original's `AnthillMainLoop::idle` passes InputMoved the points of the
  fingers that moved in the frame; the port passes every finger down whenever one moved, so a pinch with one finger
  held still still zooms (the original's InputHandler would match both ends to the one moving point and do nothing).
  With both fingers moving, as in a normal pinch, the two are the same.
- **The phone build is an APK signed with this PC's debug key**, made without gradle from the official template, the
  data inside it; the owner installs it. The phone keeps the original's controls only (no PC layer).

## Deliberate deviations from the original (bug fixes)

Each entry names: the original behaviour, the evidence, the fix, the test that shows both, and whether level balance changes.

- **One ambience at a time.** The original starts the `ambience1` loop in every `World::Start` (each level, each return
  to the menus) and never stops it, so the loops pile up on the 4 voices and steal them from the effects as the game
  goes on (evidence B: no StopCue for it in the decompile; the oracle's boot -> level 0 -> menus run starts it twice and
  stops it never). The port stops the previous World's ambience when the next World is made (`Sound.world_made`). The
  call log is the same (`tests/sounds.gd`); level balance does not change.

## Maps, unlocking and the end of a level (2026-12-28, version 1.3.1)

Reported by the owner on the phone: after the first map the next one could not be played. The PC build had it too.
Evidence C (read in the original's code; the campaign menus were not run in the oracle for this) unless said otherwise.

- **What opens a map.** `CampaignMenu`'s constructor opens a territory when its `UnlockedByLevel` is empty or that level's
  score is at least 1 (map1 by level6, map2 by level13, map4 by level20). `OpenTerritory` opens its first level. The port
  had read only the levels' `Connections`, which never cross from one map to the next. It is worked out from the saved
  scores, so a save that already has level6 won opens map 2 without playing it again.
- **Level buttons on maps 2 to 5** are named by the level (`button_level7`), not by the place on the map. The port looked
  for `button_level0` on every map, so all levels outside the first map had no tap area.
- **Infinity** (`Type="OneLevel"`) has no level map: a tap on it starts its level (`OnMapPressed`), as in the original.
- **A win is saved when the won screen appears** (`World::Update`), not at Continue: Play Again or closing the app there
  no longer loses it.
- **Stars** use the level's own `StarsFromVictory`.
- **Infinity's end, known gap (default, not asked).** The original has its own `GameWonSurvivalMenu`; it is not ported. The
  score is saved as the best score and both are written on the normal Game Over menu.
- **New! on Infinity** goes away at its first play: inferred from the setting's name (`NotPlayedInfinityMode`).

Test: `game/tests/campaign_unlock.gd` (28 checks, real taps: every map opens after its level and its first level starts).
