# Plan: Anthill remaster

Phase 1 (this commit) is done: set-up, inventory (`RECON.md`), oracle proof, this plan. Nothing of the
game is built yet. The method is the one that finished 9 Heroes: the original's own code is the
reference, every rule is compared with it, drawing is separate from the rules.

## Rules for the whole project

1. Order: Stage 1 faithful port, then Stage 2 HD remaster, then Stage 3 comfort options. A stage starts
   when the one before passes its finish line.
2. `original/` and `assets_original/` are never changed, and never committed (git-ignored).
3. Evidence for each checklist row, the strongest available, named in `docs/PARITY_CHECKLIST.md`:
   - **A** seen in the running original (only if the owner later allows an emulator or phone recording;
     at present none is allowed, so A is not available),
   - **B** the original code ran in `tools/oracle` with the same inputs and the port gives the same result,
   - **C** read in the code only, with the reason B was not practical.
4. The simulation is a fixed-step plain-data model (no nodes, no drawing), 60 steps per second; the
   drawing reads its state. Speed options run more steps, never longer ones.
5. Every value comes from the original data files or from a recovered table with a `source` note
   (function name and address). Original quirks are kept unless the owner decides otherwise.
6. **New screens are built from the game's own art** (its panels, buttons, fonts, sunburst, pen strokes,
   ant close-ups in `menus.bin` and `loader.bin`) and must look like part of the game. Never a generic look.
7. Test windows open on the Arzopa (second monitor) and are silent (`--audio-driver Dummy`).
8. Commit after each meaningful step; never push.

## Stage 1: faithful port (Windows first, then the phone)

| # | Milestone | Done when |
|---|---|---|
| 1.1 | **Tool set-up.** Own Python environment for the oracle (unicorn, capstone: needs the owner's yes to install, otherwise keep running the 9 Heroes one in place); Ghidra 12.0.4 (already on this PC) decompiles the `imf` functions into `build/decompiled` | decompiled C of all 1,711 game functions, searchable by name |
| 1.2 | **Data converters** (Python, repeatable): levels and game data XML read the way RapidXML reads them -> `data/*.json`; `.bin` scenes -> symbol, timeline and shape tables; atlases cut into frames; fonts imported; Musepack -> Ogg | `tools/check_data.py` passes: counts, every referenced sprite, sound, position and text key exists; the scene reader is compared with the oracle's `BinXmlReader` on all 5 files (done for 2 in Phase 1) |
| 1.3 | **Whole-level oracle.** Hook `FileHandler`, textures, sound and GL in Python; run static constructors; build `World` with the original code; step it with a fixed 1/60 s; feed recorded touches; record every entity each step (position, health, state, target, carried resource), the score, resources, wave, spawns and sounds | `level0` plays 60 s in the oracle without errors; a recording exists |
| 1.4 | **Simulation port** in GDScript, system by system, each compared with oracle recordings before the next: random generator (done as a model), level loading and positions, spawn system and decks, path finding, cell grid and push, trails (drawing, splines, retract, trail menu), workers and resources, soldiers, spitters, bombers and airstrikes, each enemy AI machine, projectiles, splash, death explosions, hives, scoring, waves, win and loss, Infinity mode | `tools/run_tests.py`: every recording replays in the port with identical values on every step |
| 1.5 | **Drawing** of the simulation from the original timelines and sheets at 480x320 logical size, iPhone or iPad layout by aspect ratio; camera scroll and pinch zoom | screenshots of chosen steps match the oracle's draw calls (sprite, frame, position) |
| 1.6 | **Menus and flow**: logos, main menu, map and campaign screens, level loader with tips, upgrade screen, pause, options, game over, level won, survival result, credits, tutorial; settings and progress saved locally; services removed | each screen compared with the oracle's menu draw calls; save, load, reset work |
| 1.7 | **Bot**: draws trails and buys ants by simple rules; plays every level to an end | all 35 levels and 10 minutes of Infinity without errors |
| 1.8 | **Builds**: Windows build from a clean folder; Android build (arm64) for the Fold 6, installed by the owner | both start and play `level0` |

## Progress (2026-12-18)

| # | State | Evidence |
|---|---|---|
| 1.1 | Python environment done (`.venv`: unicorn 2.1.4, capstone 5.0.9). Ghidra decompile not started. | `tools/oracle/probe.py`: all compared values identical |
| 1.2 | Started. XML -> `data/xml/` (`tools/convert_xml.py`, RapidXML rules, incl. `<` allowed in element names); music -> `data/music/*.ogg` (`tools/convert_music.py`); scene files: the fast reader builds the same tree as the original `BinXmlReader` on **all 5** `.bin` files (`tools/oracle/fastbin.py`). `tools/check_data.py` cross-checks levels, waves, decks, pre-spawns, tutorials, creeps, resources, territories and music against each other and the `.bin` marker names: 0 problems. Scene files are read in the port too (`game/scene/scene_file.gd`: symbols, instances, key transforms, labels, shapes); atlases and BMFont fonts are read at run time from the original files (`game/draw/atlas.gd`, `bmfont.gd`). | counts 299 waves, 1,371 spawn objects, 46 decks, 213 tutorial steps, 35 creeps, 43 resources, 12 upgrades, 6 territories, 36 levels; 4 tracks same length after conversion |
| 1.3 | **Working, with scripted player input.** The original boots in the oracle (118 constructors, `AnthillMainLoop::init`, logos, loading, menus), picks a level with `Menus::StartGame`, and runs `System::Update` at 1/60 s. `tools/oracle/record.py` writes every creep each 0.1 s. Deterministic (two runs, same SHA-256). Drawing does not change the simulation (frame 1794 of level 11 identical with and without `System::Draw`). **Player input works too:** `tools/oracle/play.py` feeds touches through `System::InputBegan/Moved/Ended` (480x320 logical screen) from a per-level script; `scripts/level0.py` plays the whole tutorial level (scroll, pinch, trails, trail menu, buying, deleting a trail, both waves) until the game builds its won screen, presses Continue and is back in the campaign menus. Recordings now hold score, food, wave and tutorial step, and every touch with its frame. | `build/oracle/level0.play.jsonl`: level 0 won at frame 10477 (174.6 s of game), score 246, 414 touches, back in the campaign menus at frame 10683; two boots and plays give the same file (`--twice`, SHA-256 90f01fdb...). Picture `build/oracle/level0.play.png`. `build/oracle/level11.jsonl` (180 s, 27 creeps, the hive is destroyed; same SHA-256 after this phase's oracle changes). Picture `build/oracle/level11.png` |
| 1.4 | **Started: level 11 without player input is identical to the oracle for 180 s.** `game/` (Godot 4.7.2) loads `data/`; ported: randomizer, level data, spawn decks and queue, spawn timing, entity ids, path finder (tree exported from the original), creep timers, HiveHunter and ResourceHunter machines with their instructions (FindClosestHive, WobblyDirector, MoveTarget, TurnLeft/Right, MoveInsideWorld, MoveAwayFromObstacle, FindClosestResource, FindResource, Attack, RandomDirector), movement and turning, push (creeps and hives), AttackTarget/HitTarget/KillTarget for hives and resources, camera-shake draws, the lost-screen freeze. **Level 0 with player ants matches the oracle on all 10,680 frames, to the won screen**, fed the oracle's trail, buying and tutorial commands (`game/tests/replay_play.gd`, `tools/compare_play.py`): trails and splines, hive spawning, workers gathering, carrying in groups and fleeing, soldiers fighting, creep hits and deaths, score, food bugs. The real TutorialSystem now runs in the port (matches on all frames). **Level 0 from the recorded touches, with no command fed, matches the oracle on all 10,680 frames** (`tools/play_compare.sh level0 100000 touches --cam`: simulation, tutorial, camera and the oracle's trail-drawing calls): InputHandler, Camera, World::Input, trail drawing (TrailSimulator::Input, ActiveTrailInput, edge scroll, hold to select), trail menu, delete button, toolbar and tutorial menu buttons (hit areas built from `Sprites/ingame.bin` by `game/scene/ui_layout.gd`, checked against the original's objects exported to `data/ui.json` by `tools/oracle/export_ui.py`). Not yet: spitters and projectiles, other machines. Method and findings: `docs/PORT.md`. | `tools/port_replay.sh level11 180 6`: 1,800 rows, 39,458 creep rows equal (x, y, rotation, health, radius), hive and resources equal; randomizer state equal on every traced frame. Level 0: ids, positions, health, random state, food and score equal on all 10,680 frames (`python -I tools/compare_play.py level0`: MATCH); `tests/spline_check.gd`: 4 trails, 0 differ |
| 1.4 levels | **2026-12-20: every level without input, 240 s each, against the oracle** (`tools/sweep.sh`): ported the behaviour machine engine as the original runs it, projectiles (mortar, homing, timed, bomb, anti-air), splash damage, death explosions, ranged attacks with ammo and reload, bunkers (termite hive guards), the shield bug, slow effects, the push mask, dead creeps out of the AI pass. Not yet: bomber bug, terror bug's Suicide, AA bug's FaceTarget / AttackSimultaneous, the ant bomber run, the burner projectile, Infinity mode's wave generation. Per level: `PORT.md`, "Every level without input, and the bot". | `tools/sweep.sh 240` (`build/logs/sweep_all_3.txt`): all 34 campaign levels MATCH for 240 s (1-27, 30-36; level 11 to 180 s, its recording's length); level 99 differs from frame 0 (Infinity waves not ported). `tools/check_all.sh` (level 11, level 0 commands and touches) MATCH |
| 1.7 | **Bot started (2026-12-20)**: `game/tests/bot.gd` plays a level by simple rules through the simulator's commands; `tools/bot_all.sh` runs all levels. | every level ends (won or lost) with no script error except levels 1 and 31 (their tutorials wait for the bomber run, not ported); level 99 runs 10 minutes with no error (its waves are not the original's) |
| 1.5 | **Started: level 0 is drawn live in a Godot window** (`game/main.tscn`; left mouse button = finger, wheel = zoom) from the port's state: backdrop, level art with parallax, hive, resources, creeps and ants, trails, trail menu, toolbar with counters and wave bar, tutorial panel with the typed message, score. The port's draw list has the oracle's format and is compared with the original's own (`tools/oracle/draw_frames.py`, `tools/compare_draws.py`, `tools/side_by_side.py`). Sprite clocks (SpriteSimulator), creep animation labels, the Visualizer's draw order, effects (fight clouds, death drops, splat marks with their fade), trail retraction, the handle marker, the wave bar's colour and pulse and the real parallax projection are ported. Also ported: the exact font layout (Font / FontLayout), LabelMenuItem text fields, floaters, health bars, the tutorial and banner PrimitiveBatch masks, the air group's perspective, banners' texts, menu quad depths and item flags. Menus run as the original's AbstractMenu (`game/draw/menu.gd`: sprite clocks, intro / idle / outro, items): tutorial panel, toolbar, banners, trail menu arrows. The won screen (GameWonMenu: dark rect, 9-slice panel, labels, stars, score count-up, Continue / Play Again, the System's fade-out) and the red damage flash (Toolbar's ShadedQuads when the hive is hit) are ported. **1.6 started:** the game runs from the boot (`game/flow/`): logos, loading menu, main menu, campaign and map menus, level 0 from the map, back to the map after a win, Play Again, pause and game over menus (in the World's menu slot, equal to the oracle's draw lists), the map's dotted paths and New! badges, progress saved locally (`user://progress.json`: unlocked levels, best scores; `SaveData`). The return from a level (loading menu over the reloading menu world) and the upgrades menu it opens after a win (buying with stars, locks, the bought upgrades' effects on the units in play, Back to the campaign with the territory open, also from the campaign's Upgrades button) equal to the oracle; the shop's star packs as cheat switches (opened by Buy stars) and Scoreloop as a local best scores screen, in the game's own art. Not yet: options, credits, the upgrades menu's native help box. | **Whole draw lists** (`tools/port_draws.sh level0 <frames>`: every op) equal at all 22 oracle frames from 125 to 10670, including the tutorial, toolbar and banner animations and the won screen (10477-10480, 10520, 10600, 10670). Boot: `tools/port_draws.sh boot <frames> --no-world-quads` equal on all 84 dumped frames 2-656 (logos, campaign menu, map with paths); pause `level11_pause` 12/12 and game over `level11_lost` 14/14 equal; the return after level 0's win and the upgrades menu (10676-10900, `--no-world-quads`); the damage flash `level11_flash` 10/10 (2452-2475); `build/shots/boot/boot_sides.png`; `game/tests/chain.gd` (boot -> level 0 -> pause: Continue, Restart; game over: Play Again; pause -> Close -> map; a win saves and opens level 1 and the upgrades menu: buy Speed, cheats through Buy stars, Back to the campaign, Upgrades again, the upgrade in the next level; best scores: 22 checks). `build/shots/level0_{300,1500,5000,8400,9573,10400}_side.png` (oracle left, Godot window right); fonts: 356 oracle layouts, 0 differ; creep animation labels equal (1275 changes) |
| 1.6 sound | **Done (2026-12-19)**: the effects and music play as the original's AudioHandler does (`game/audio/`: 4 voices, the cue table, music with fade-in, World::Start music and ambience, every cue at its event), the Options sliders set the volumes live, closing waits for the playbacks to be freed. Effects converted by `tools/convert_sounds.py`. | `game/tests/sounds.gd`: level0 (16 kinds, 1594 calls), level11 and the boot equal to the oracle's recorded calls (`tools/audio/oracle_sounds.py`), `SOUND MATCH` |
| 1.8 | **Android app built (2026-12-20)**: `tools/build_android.py` -> `../build/android/Anthill.apk` (arm64, debug key, data and HD art inside); phone mode (`Pc.phone`): real fingers with pinch zoom, no PC keys or hints, both Fold 6 screens filled (widescreen), Back and app pause. The Windows release rebuilt with the sound (`tools/build_release.py`). Installing on the phone is the owner's step. | `tests/phone.gd` `PHONE OK` (level 0 starts and plays from finger taps, pinch zooms); apksigner v2/v3, zipalign, aapt2 badging; `build/shots/phone/` |
| 1.4 finish | **2026-12-20**: level 1's tutorial as the original (trigger flags in loops, ShowEffect, x;y camera targets, bombs' direct hits), the Burn upgrade (burners from the bombs), Infinity's used stars from the save, the airstrike bomber's loop sound; oracle recordings with input for the burner, terror and AA bugs. | level 1 from its touches: all 1277 rows to the loss, tutorial and camera included; `level1.burn` 1200/1200; `level21.bomber_immortal` 2000/2000 (terror bug); `sounds.gd level1/level0/level11` SOUND MATCH; levels 8 and 25 with input diverge at 87 s / 46 s before or apart from the new bugs (counts close; PORT.md) |
| 1.4 gameplay | **2026-12-20**: healing food (earth), milk larvae (food per second, toolbar icons), DisbandGroup, obstacle pushes in trail drawing, the levels' ant limits (MaxWorkers...), slowed creeps recovering, the food label's pulse; grenades and the spitter's Rapid Fire / Goo / Splash checked in play. New oracle play script `scripts/gameplay.py`, `tools/gameplay_compare.sh`. | `level25.heal` 756/3016 rows, all 18 heals on the oracle's rows; `level26.larva` 1048/3016 rows, food equal on all 3016; `level19.army` 300/3016 rows (control without upgrades: 156), soldiers 25/25, spitters 11/11; larva icon draw lists equal (3060, 3200); check_all MATCH x3, sweep 35/35, sounds MATCH, bot all levels `missing []` |

## Stage 2: HD remaster

**Started (2026-12-18), the art layer:** every picture the game draws (98: sheets, font pages, menu bitmaps,
backdrops, panel pieces) has an HD version in `assets_hd/` (`tools/hd/upscale.py`, 4x, 2x for the two big sheets;
`tools/hd/check.py` all pass), swapped in at load by `Atlas.texture` with the original's size reported, so the draw
lists and every Stage 1 test are unchanged. On for play, off in tests, `ANTHILL_HD=0/1`, F2 while playing. Side by
side pictures in `build/shots/hd/`. Details and what still looks wrong: `PORT.md`, "HD art". Not yet: the CJK font
pages, GPU packing, `ART_REVIEW.md` contact sheets, the modern-feel effects below.

- Sample first: one ant, one enemy, one level ground with parallax, one menu, side by side with the
  original; fix the recipe, then run all.
- `assets_hd/` with every picture at 4x, same names and frame layouts, made by one script (the 9 Heroes
  Real-ESRGAN pipeline is on this PC). Checks: size ratio, transparent edges, anchors, frame counts.
  Contact sheets inspected, weak results listed in `ART_REVIEW.md`.
- Original/HD switch at any time. Stage 1 tests give identical results in both modes.
- Modern feel, visual only and switchable: smooth motion at the display's rate (the Fold 6 runs 120 Hz),
  soft shadows, light, particles for deaths and explosions, gentle screen shake.
- Fonts: the original bitmap fonts scaled, or matching vector fonts if available locally.

## Stage 3: comfort options

1x, 2x, 3x speed (more steps, same results), pause anywhere, keys and mouse on PC (drag trails with the
mouse, wheel zoom, rebindable keys), windowed/borderless/fullscreen, resolution and UI scale, volume
sliders, several save files, larger touch targets and Fold-aware layout on the phone, language choice
among the 13. All optional; with defaults the Stage 1 tests are identical.

**Started (2026-12-18), widescreen:** any window shape (16:9, 16:10, 21:9, 4:3) is filled without black bars: the
world shows further sideways (or up and down), the level's HUD is pinned to the window's edges and corners, menus stay
centred over the menu world, which fills the sides. A drawing change only (`game/draw/wide.gd`, Painter): the draw
lists, the simulation and its camera are unchanged, touches map to the world point drawn under the finger and pinned
buttons are pressed where they are drawn. On for play, off in tests, `ANTHILL_WIDE=0/1`, F3 while playing; the window
resizes freely. Checks: every Stage 1 check unchanged (widescreen off), and `tools/check_wide.sh`: level 0 from the
recorded touches through a wide window's mapping MATCH at 21:9, 16:9, 16:10 and 4:3. Details: `PORT.md`, "Widescreen".

**Started (2026-12-19), PC controls and settings:** the original's Options menu is ported (draw lists equal to the
oracle's) and opened by the main menu's Options button; the PC settings are more pages of it (Picture: window mode, size,
VSync, frame-rate cap, monitor, HD, widescreen; Keys: every binding with its mouse alternative, rebindable, edge
scrolling, key hints, the controls guide), saved in `user://settings.json`. Keyboard and mouse: camera keys, right-drag,
Shift+wheel, pinch, wheel zoom, click to select a trail, Delete, Esc / right click, 1-4 buy and pick, Enter for Next and
menus, P / Esc pause, focus loss pauses, menus by arrow keys; key hints on the toolbar and the trail pop-up; a one-time
controls guide; tutorial texts in PC wording. Everything ends in the calls a finger or the original's button makes, so the
simulation and its tests are unchanged. Not yet: speed-up, several save files, UI scale, languages. Details: `PORT.md`,
"The Options menu and PC play".

## Tests that prove parity

| Test | What it compares |
|---|---|
| Unit models vs oracle | random generator, falloff, push (done), then each formula as it is ported |
| Scene and data loading | node trees and every value the original reads from the `.bin` and XML files |
| Recordings (`tests/golden`) | same level, seed, touches and 1/60 s steps: every entity's position, health, state and target, resources, score, wave, spawns, sounds, every step |
| Screens | the oracle's draw calls (sprite, frame, position, text) at chosen steps vs the port's |
| Bot | every level to an end without errors; Infinity mode for 10 minutes |
| Modes | Original vs HD, 1x vs 3x: identical rule results |

## Time estimate (agent working time, at the 9 Heroes pace)

| Part | Estimate | Why |
|---|---|---|
| 1.1 to 1.3 tools, data, whole-level oracle | 2 to 4 days | the scene format is decoded; the Godot layer under the game must be faked |
| 1.4 simulation | 4 to 7 days | continuous movement, trails, path finding and 19 AI machines; `CreepSimulator` alone is 161 kB of code |
| 1.5 to 1.8 drawing, menus, bot, builds | 3 to 5 days | Flash-style timelines for every screen; two layouts |
| Stage 2 | 2 to 3 days | 4 sheets and 70 menu pictures, fewer files than 9 Heroes |
| Stage 3 | 1 to 2 days | tools exist from 9 Heroes |
| **Total** | **about 12 to 21 days** | the largest risk is 1.3; if a whole level cannot run in the oracle, AI rules fall back to C (code reading) and the estimate grows |

## Open questions for the owner

1. **Evidence A.** No emulator or phone runs are allowed now. Can you later record a few levels on a
   phone or allow an emulator? Otherwise everything rests on B and C.
2. **map6** (levels 30 to 36) is marked for the free version and probably hidden in this build. Include
   it as an extra campaign? (Recommended: yes.)
3. **Stars** were also sold. Keep stars earned by play only (recommended), or add an option that gives
   what the purchases gave?
4. **Infinity mode leaderboard** (Scoreloop) is gone: local best scores instead? (Recommended.)
5. **Original faults** (the misspelled `Inteval` that the original ignores, and any found later): keep the
   original behaviour, as in 9 Heroes? (Recommended.)
6. **Python packages**: may this project get its own unicorn + capstone (17 MB from pypi.org), or keep
   running the 9 Heroes environment in place?
7. **Music conversion** with the ffmpeg already installed on this PC (Musepack to Ogg): fine?
8. **Phone build**: debug-signed APK that you install yourself, or a release key? Which Android version
   is on the Fold 6 (sets the minimum SDK)?
9. **Logos** (Image & Form, Thumbstar, Nordic Game) at start: keep as in the original?
