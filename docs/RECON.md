# Recon: Anthill (Android, 1.0.8, SK Telecom T store build)

Phase 1 inventory, 18 December 2026. Everything here comes from reading the files of the APK and the
symbol table and machine code of its native library. Nothing was run on a phone or emulator, so no
statement here has evidence level A yet. Levels used below: **B** = the original code was run in the
oracle and compared, **C** = read in the code or data only.

## Summary

- **Engine:** Image & Form's own C++ engine (namespace `imf`, 139 source files) running as a module inside
  an early, pre-open-source Godot ("Godot Engine v0.99", library version 1.5.7 per the brief).
  Godot only supplies the platform: window, input, GL, sound, Java bridge. The game itself, menus
  included, is `imf` code. `engine.cfg` sets `main_loop_type="AnthillMainLoop"`.
- **One native library**, `lib/armeabi/libgodot_android.so` (16,876,415 bytes, ARMv7 with VFP, soft-float
  calling convention), **with its full symbol table** (`.symtab`, 80,136 named symbols, 1,711 `imf`
  functions, 1.70 MB of game code) and the names of the source files. It imports only libc, libm,
  libstdc++ (new/delete), GLES 1/2, liblog, libz and libdl: 282 imported symbols.
- **Most numbers are data:** units, resources, upgrades, campaign map, levels and waves are XML; level
  geometry, sprites, animations and menu layouts are in binary scene files (`.bin`) whose format is now
  decoded (section 5).
- **Behaviour is code:** the 19 AI machines, trails, path finding, spawning, damage, scoring, stars and
  every menu are C++ only (section 8).
- **Oracle: feasible, proven on real functions** (section 9): the original random generator, two
  physics helpers and the original binary scene reader ran headless in Unicorn and matched a Python
  model value for value, the scene reader on all 374,709 nodes of `Sprites/ingame.bin`.
- **Recommended engine: Godot 4.7.2**, as for 9 Heroes (section 11).

Correction to the brief: `CalculateLevelCosts` is libwebp's `VP8CalculateLevelCosts` (picture decoding),
not game code. `BomberBug` is the name of an AI machine (a string in the data and the code), not a C++ class.

## 1. The package

| Item | Value |
|---|---|
| File | `original/anthill.apk`, 20,444,603 bytes, unchanged |
| SHA-256 | `73591d467678b81da9e423554ae7f9e5f1508c0955421169db8f6969db334611` (also in `original/SHA256.txt`) |
| Signature | Thumbstar's certificate; all 990 manifest digests match (checked before Phase 1) |
| Package | `com.thumbstargames.anthill`, versionName 1.0.8 |
| Store | SK Telecom T store (Korea): `[SKT]` block in `engine.cfg`, `SKTIAPActivity`, Korean purchase layouts |
| Unpacked | `assets_original/apk/` by `tools/unpack.py` (refuses paths outside the folder, checks the hash, marks files read-only): 993 files, 40,333,666 bytes |
| Screen | logical 480x320 ("fake screen size" in the developer log), art authored for a 1024x768 stage, `hi_res_scale` 2; the test device in the log was 1024x600 |
| Developer leftovers | `assets/out` (a desktop run log from `/home/punto/godot_wii/trunk`), `assets/savedata.dat` (a developer save: all 12 upgrades, every level at 99999), `export.db`/`ie.db` (Godot editor import/export databases), `types.cache` (resource path to type list) |

### File groups

| Group | Files | Bytes | What |
|---|---|---|---|
| `lib/armeabi/libgodot_android.so` | 1 | 16,876,415 | all native code |
| `classes.dex` | 1 | 1,552,184 | Java: Godot Android shell, Scoreloop, AdWhirl, billing (Google, SKT) |
| `assets/Sprites` | 7 | 4,500,228 | in-game sprite sheets and `ingame.bin` scene file |
| `assets/Levels` | 4 | 3,436,528 | level art sheet and `levels.bin` scene file |
| `assets/Fonts` | 142 | 5,138,541 | 59 BMFont `.fnt` + 83 `.webp` pages |
| `assets/Music` | 8 | 2,400,372 | 4 Musepack `.mpc` + 4 empty `.mp3` names |
| `assets/Sounds` | 48 | 1,469,984 | 24 `.wav` + 24 empty `.caf` names |
| `assets/Menus` | 141 | 1,256,428 | 3 scene files + 69 `.webp` pictures + 69 empty `.png` names |
| `assets/engine.cfg` + db/cache/log | 8 | 842,209 | settings (the boot logo is 777 kB of hex inside it) |
| `assets/Language` | 13 | 610,104 | texts, 13 languages |
| `res/` | 134 | 324,439 | Android launcher icons and Java UI layouts (billing, ads) |
| `assets/Backdrops` | 8 | 302,562 | 4 ground textures (+4 empty names) |
| `assets/LevelData` | 37 | 291,929 | levels as XML |
| `xml/`, `xml_kt_lg/` | 52 | 413,381 | SKT/KT/LG payment and login popups |
| `META-INF` | 3 | 172,113 | signature |
| `assets/GameData` | 4 | 63,327 | units, resources, map, upgrades |
| `assets/Textures`, `theme`, `Shaders`, `scene` | 41 | 38,449 | small textures, a Godot theme, 8 GLSL shaders, the Scoreloop leaderboard scene |

117 files are 0-byte placeholders with the old name (`.png`, `.mp3`, `.caf`): the data still names the
`.png`/`.mp3` and the engine remaps to the `.webp`/`.mpc` beside it.

## 2. Level XML (`assets/LevelData`, 37 files)

`level0` to `level27` (campaign 1 to 4), `level30` to `level36` (map6, see section 4), `level99`
(endless "Infinity" mode, 28 kB) and `menu.xml` (the level shown behind the main menu).

**The files are not valid XML.** `level0.xml` starts with a comment and a BOM before the declaration,
`<StartResources>45</StartResouces>` closes with a different name, `Name="firebeetle"Position="spawn0"`
has no space, `Inteval` is misspelled 4 times and `<pawnObject>` appears twice. The original parses them
with **RapidXML through boost::property_tree** (`modules/anthill/boost/property_tree/detail/rapidxml.hpp`
in the library), which does not check closing-tag names. The port's loader must accept the same input
and read it the same way (misspelled attributes are simply not seen by the original).

Structure, with counts over all 37 files (`python tools/survey.py` prints the full table with examples):

```xml
<Level>
  <Sprite>level1</Sprite>                         <!-- symbol in Levels/levels.bin: art + geometry -->
  <BackdropTexture>Backdrops/dirt01.png</BackdropTexture>
  <Music>Music/time_lapse.mp3</Music>
  <HivePosition>hive1</HivePosition>              <!-- named point in the level symbol -->
  <StartResources>45</StartResources>
  <StartWorkers>0</StartWorkers>  <StartSoldiers>-1</StartSoldiers>   <!-- -1: unit not available -->
  <StartSpitters>-1</StartSpitters> <StartBombers>-1</StartBombers>
  <MaxWorkers>10</MaxWorkers> ...                 <!-- 2 files -->
  <Decks><Deck Id="deck0" Positives="5" Negatives="5"/></Decks>
  <PreSpawns>
    <SpawnObject Type="aphid_pool" Name="res2" Position="spawn4" SpawnChance=""/>
  </PreSpawns>
  <Waves>
    <Wave Time="60">
      <SpawnObject Type="firebeetle" Position="spawn0" TimeStart="1.0" Count="3" Interval="0.5|2.0" SpawnChance="deck0"/>
    </Wave>
  </Waves>
  <Tutorial>
    <TutorialStep Name="do_path">
      <Message Text="tutorial_level0_step4" Character="worker" Speed="50"/>
      <Flag Enable="FreezeAllInput" End="1.5"/>  <Flag ThisStep="BlinkUnit" Name="res1"/>
      <Flag Trigger="CenterCamera" Position="hive1" Zoom="1"/>
      <Transition Destination="do_trail_menu" Signal="trail_menu_shown"/>
    </TutorialStep>
  </Tutorial>
  <InfinityMode>                                  <!-- level99 only -->
    <PointFactor Type="Linear" ValueA="15" ValueB="1.0"/>
    <WaveGroup Name="bosswave1" Type="boss" WaveTime="100" StartWave="12" EndWave="15" PointMultiplier="1.5">
      <GroupItem Type="furbug" Weight="1" StartWave="1" EndWave="-1" MaxPerWave="2" MinTimeStart="10"
                 DeploymentGroup="bosswave" MaxPlayerUpgradeLevel="10"/>
    </WaveGroup>
    <DeploymentGroup Name="east_west"><Deployment Name="..."><SpawnPoint Name="spawn2" TimeStart="0.0" Interval="0.5"/></Deployment></DeploymentGroup>
    <SpecialEvents DeckPositives="1" DeckNegatives="1">
      <Event Name="SpawnEmerald1" Type="emerald" SpawnCount="1" MaxCount="2" StartWave="10" EndWave="-1"/>
    </SpecialEvents>
  </InfinityMode>
</Level>
```

| Tag | Count | Attributes / content |
|---|---|---|
| `SpawnObject` | 1,371 | Type, Position, SpawnChance (empty or a deck id), Count, TimeStart, Interval, Name; ranges written `a\|b` |
| `Wave` | 299 | Time (seconds) |
| `Deck` | 46 | Id, Positives, Negatives: a shuffled deck decides which `SpawnChance` entries appear (`Level::RollDeck`) |
| `TutorialStep` / `Message` / `Flag` / `Transition` | 213 / 200 / 353 / 228 | tutorials in 26 levels; Flag kinds Enable, Disable, ThisStep, Trigger (HideToolbar, FreezeAllInput, FreezeSimulatorInput, FreezeSpawnSystem, BlinkUnit, BlinkToolbar, CenterCamera ...); Signals `done`, `scrolled`, `zoomed`, `timerN`, `trail_menu_shown` ... |
| `WaveGroup` / `GroupItem` / `Deployment*` / `SpawnPoint` / `Event` / `PointFactor` | 13 / 87 / 8+25 / 109 / 11 / 6 | Infinity mode only |
| Level header tags | 37 each | Sprite, BackdropTexture (4 textures), Music (4 tracks), HivePosition, StartResources, StartWorkers/Soldiers/Spitters/Bombers |

Positions (`spawn0`, `hive1`, `res1` ...) are **named shapes inside the level's symbol in
`Levels/levels.bin`**: `Rectangle` (spawn areas, `worldarea`), `Point` (single spots), and polygons
(`barrierN`: obstacles). Comments in `level0.xml` say enemies and aphid pools use spawn 1 to 9, earth pools
20 to 29 and bunkers 30 to 39.

## 3. Game data (`assets/GameData`)

| File | Entries | Fields |
|---|---|---|
| `creeps.xml` | 35 creeps: 6 ants (worker, soldier, spitter, spitter_bunker, bomber, worker_group), 20 bugs, 8 termites, 1 neutral bunker | Type, Owner, Group, Category (ground, ground_ranged, air), AIMachine, Sprite, Cost, MinSpawnTime, Health, MoveSpeed, Rotation speeds, radii (Base, EnemySearch, Attack, Territory, DamageSplash, Backup), Attack (Damage, Type, DelayTime, WarmupTime, AngleSegments, Inaccuracy, Animation, Ammo, ReloadTime), Projectile, Defense type, death explosion (type, damage, radius, group, shake), DeathResource, ScoreOnKill, SpawnDefinitions (hives), PrioritizedTargets, sounds (AttackCue, KilledCue, LoopCue) ... 77 tags |
| `resources.xml` | 43: aphid/larva/earth pools and their pieces, milk larva, emerald, ruby, 28 bodies and body parts of killed creeps | Value, ValuePerSecond, Score, Weight, CarrySpeedMultiplier, Health, PoolAmount, PoolResourceType, GivesHealth, CollectCue |
| `territories.xml` | 6 maps, 36 levels | map0 (level0-6), map1 (7-13, unlocked by level6), map2 (14-20), map3 = Infinity (level99), map4 (21-27), map6 (30-36, `AvailableInVersion="anthill.free"`); per level: title key, introduced unit types, 1 to 3 star score tiers (72 tiers), connections, BossLevel, FinalLevel |
| `upgrades.xml` | 12: 3 per ant type, each requiring the previous | Name, UnitName, Cost (in stars: 1 to 8), Effect (multiplier or chance; what it changes is code) |

Example ants (Health / damage / speed / cost): worker 10 / 2 / 50 / 5, soldier 175 / 7 / 65 / 10,
spitter 30 / 15 / 45 / 15, bomber 90 / 100 / 120 / 30. Bosses: greenboss 5,000 HP, supergreenboss 15,000.

## 4. Campaign and modes

- 4 campaigns of 7 levels (map0, map1, map2, map4) and Infinity mode (map3, `level99`). Stars come from
  score tiers per level and pay for upgrades; `SessionSystem` counts total, used, free and bonus stars.
- **map6** (levels 30 to 36) is marked `AvailableInVersion="anthill.free"`, so this paid build probably
  hides it. Its levels are complete in the files. To decide (open question 2 in `PLAN.md`).
- Settings saved by the original (`SettingsHandler`, file `user://.anthill.settings`): MusicVolume 0.5,
  SoundVolume 0.8, BoughtStarsTier1/2, CampaignsUnlocked, NotPlayedInfinityMode, NotPlayedCampaign4,
  SeenUpgradeScreen, RatingCounter, DemoBestScore, Level, LevelWon, CurrentTerritory, FirstCampaignVisit ...
  Progress: `SessionSystem::Load/Save`, file `savedata.dat` (text: upgrade names, then `levelN score` lines).

## 5. Scene files (`.bin`): sprites, animations, level geometry, menu layouts

| File | Bytes | Nodes | Symbols (bitmaps / clips) | Stage |
|---|---|---|---|---|
| `Sprites/ingame.bin` | 2,438,327 | 374,709 | 973 (408 / 565) | 1024x768 at 60 fps |
| `Levels/levels.bin` | 1,659,973 | 294,792 | 1,237 (428 / 809) | 10296x6744 |
| `Menus/menus.bin` | 421,357 | 79,191 | 516 (127 / 389) | 1024x768 |
| `Menus/loader.bin` | 34,110 | 6,714 | 65 (19 / 46) | 1024x768 |
| `Menus/logos.bin` | 8,323 | 1,427 | 6 (2 / 4) | 1024x768 |

**Format** (read from `imf::BinXmlReader::BinXmlReader` and `::AddItem`, confirmed by the oracle, B):
one flag byte (1 in all five files = compact), then a tree of nodes: `string\0 u16-child-count children...`
(with flag 0 each node carries two strings). It is a serialised boost::property_tree **with the key names
dropped**, so a value's meaning is its position; the field order is fixed by the code that walks it
(`BinXmlReader::Step/StepSibling/Get` in `SpriteSet`, `SpriteManager`, `Level`, `ReadTransform`).
`tools/binxml.py` reads all five files to the last byte.

**Content**: an exported Flash library. The first node holds the stage (width, height, fps). Every
other top-level node is a symbol: `[id, name, linkage, x, y, ..., width, height]`, then its timeline
(layers, frames, placements of other symbols with a transform). Bitmap symbols are named
`$sym_NNN[4444]`, where `[4444]`/`[8888]` is the texture format to use (RGBA4444 or RGBA8888).
Named clips include the unit sprites from `creeps.xml` (`ant_soldier` ...), UI parts (`button_worker`,
`wavebar`, `label_resourcecounter`), and **two layouts of every screen: `_ipad` and `_iphone`**
(`ui_ipad`, `ui_iphone`, `menu_main_ipad`, `menu_main_iphone`, each with `_intro`, `_idle`, `_outro`).
Text areas are `label_*` placeholders with a `polygon_*` bound; buttons have `polygon_*_bounds`.
Level symbols (`level1`) have layers `ground`, `parallax_low/med/high`, `plants` and, in `level1_ground`,
the named shapes `worldarea`, `spawn0..`, `hive1`, `barrier0..` (section 2).

## 6. Pictures, fonts, sounds, shaders

**Pictures**: 178 readable (webp, one png, one gif); 117 empty placeholders.

| Sheet | Size | Frames | Frame list |
|---|---|---|---|
| `Sprites/ingame_0[4444].webp` | 1752x1776 RGBA | 337 | `ingame_0[4444].txt` |
| `Sprites/ingame_0[8888].webp` | 486x238 RGBA | 15 | `ingame_0[8888].txt` |
| `Levels/levels_0[4444].webp` | 1858x1792 RGBA | 42 | `levels_0[4444].txt` |
| `Menus/*_$sym_N.webp` | up to 591x157 | 1 each (69) | file name = bitmap symbol |
| `Backdrops/dirt01..04.webp` | 256 to 512 | tiled ground | |
| `Textures/*` (14), `theme/*` (3), `splash.png` | small | menu frame pieces, trail dots per ant type | |

**Frame list format** (`.txt` beside each sheet): one line per bitmap symbol,
`ingame_$sym_1004[4444] = x y width height` in sheet pixels. Bitmaps not listed in a sheet are loose
files under `Menus/`. Animation (which bitmap, where, when) comes from the `.bin` timelines.

**Fonts**: 59 AngelCode BMFont text files (`info face="Memphis-Bold" size=24 ...`, `char id= x= y=
xoffset= ...`) with 83 webp pages: `white_small`, `white_small_bold`, `white_menu_medium`,
`white_menu_big`, `map_small`, `map_medium`, `map_title`, `debug`, each with language variants
(`-ja`, `-ko`, `-ru`, `-th`, `-vi`, `-zh`, and Batang 22/26/32 for ja, zh, ru/th).

**Languages**: 13 tab-separated files (`key<TAB>"text"<TAB>"comment"`): de, en, es, fr, id, it, ja,
ko, pt, ru, th, vi, zh; 406 keys each (ko misses 1). Key groups: menu 228, tutorial 126, game 28, upgrade 24.

**Music**: 4 tracks in Musepack SV7 (`.mpc`, 44.1 kHz stereo): `menu` 36.0 s, `time_lapse` 76.6 s,
`boa_vista` 13.7 s, `the_search_continues` 10.2 s. Godot cannot play Musepack: convert once to Ogg Vorbis
(ffmpeg on this PC decodes `musepack7`).
**Sounds**: 24 PCM wav, mono, 22.05 or 44.1 kHz (ambience, bomb, crunch, deaths, hive warning,
mortar, spit, text blip, victory fanfare ...).
**Shaders**: 8 GLSL ES (BasicEffect Color/ColorTexture, BloomExtract, Blur; the blur is commented out
and returns the texture unchanged).

## 7. Services in this build (all dropped)

| Service | Evidence | Port |
|---|---|---|
| AdWhirl ads | `GodotAdwhirl` module, `com/adwhirl/assets/ad_frame.gif` | removed |
| Scoreloop leaderboards | `GodotScoreloop`, `scene/leaderboard.gd/.xml`, `[scoreloop]` boards per level, a game secret in `engine.cfg` (not copied anywhere) | removed; local best scores instead |
| Localytics analytics | `GodotLocalytics`, `MetricsHandler` | removed |
| Google Play billing | `GodotPayments`, `iap_pub_key`, robotmedia billing service | removed |
| SK Telecom T store billing | `GodotPaymentsSKT`, `[SKT]` app id and 2 product ids, `xml/`, `xml_kt_lg/` popups | removed |
| What was sold | "stars" in two tiers (`starstier1`, `starstier2`): the upgrade currency, also earned by score tiers | to decide (open question 3) |
| Other | Game Center and Facebook buttons, "Want more?", rate, more games | removed |

## 8. Code: game systems from the symbol table

1,711 functions in namespace `imf`; full list `build/so/game_functions.txt`
(`nm -C` on the library; regenerate with the commands in section 12). Grouped:

| System | Classes (methods) | Notes |
|---|---|---|
| Main loop | `AnthillMainLoop` (Godot MainLoop), `System` (Update, Input*), `SystemComponents`, `InitializationQueue`, `AssetLoader` | game runs in `idle(delta)` -> `System::Update(float)`: **variable time step**; dev cheats scale it (x0.25, x2) |
| World | `World` (InitializeStep1-3, Update, Draw, Pause, Restart, Exit), `Ingame`, `Camera`, `CellSystem` (spatial grid), `Entity`, `GameObject` | |
| Simulation | `Simulator` (69): CreateCreep/Resource/Projectile, DamageSplash, GetFalloffFactor, HitTarget, KillTarget, FindTarget, CallForBackup, AttachCreep, TryBuyAnt, TryOrderAirstrike, AddScore, NewWave, AllWavesDone | |
| Creeps and AI | `CreepSimulator` (59, 161 kB code, the largest): Attack, FlyBomb, FlyWobblyDirector, FollowPath, FollowDirections, GatherResource, HoldTerritory, Flee, ShieldAttack, SpawnCreeps, Suicide, UpdateBomberMovement, UpdateFlyingMovement ...; `BehaviorMachine`, `StateMachine`; `Creep`, `CreepDefinition(Table)`, `CalculatePush` | 19 AI machines by name: Worker, WorkerGroup, Soldier, Spitter, BombRun, BomberBug, ResourceHunter, HiveHunter, FocusedHiveHunter, SpitterBug, TerritorialCreep, Termite, HiveSpawner, TerrorBug, AABug, ShieldBug, ShieldBugAttack, MoveRandomly, DoNothing |
| Trails | `TrailSimulator` (27): StartTrail, AddSubdividedPoints, ConstructTrail, RetractTrail, LineCollidesWithObstacles, SelectTrail, GetTotalTrailLength; `Trail`, `BuildTrail`, `CreepTrail`, `Spline2D`, `TrailMenu`, `Hive` (RegisterTrail) | the pheromone trails the player draws from the hive |
| Path finding | `PathFinder` (quad-tree, GenerateDirectionsToGoal(s): a direction field), `QuadNode`, `Polygon`, `fpLineSegment2`, `PathTools` | for creeps not on trails |
| Levels and waves | `Level` (LoadDefinition, RollDeck, GetSpawnEntry, GetPosition), `LevelDefinition`, `Levels`, `SpawnSystem` (GenerateWave, CalculateWavePoints, SelectRandomWave, Infinity boss and mini-boss waves), `TerritoryDefinition(Table)` | |
| Economy and progress | `Player` (ScoreTypeEnum), `SessionSystem` (31: scores, stars, BuyUpgrade, CanBuyUpgrade, HasUpgrade, IsUnitIntroduced, Load/Save), `UpgradeDefinition(Table)`, `ResourceDefinition(Table)`, `Resource` | |
| Projectiles and effects | `Projectile`, `ProjectileDefinition(Table)`, `Effect`, `EffectObject`, `Floater`, `ColorEffect`, `TextureEffect` | |
| Tutorial | `TutorialSystem` (21), `TutorialDefinition`, `TutorialMenu` | |
| UI and menus | `Menus`, `AbstractMenu`, `MainMenu`, `MapMenu`, `CampaignMenu`, `CampaignControlMenu`, `UpgradeMenu`, `PauseMenu`, `OptionsMenu`, `CreditsMenu`, `LoadingMenu`, `GameOverMenu`, `GameWonMenu`, `GameWonSurvivalMenu`, `BuyMenu`, `RateMenu`, `Toolbar` (OnBuyAnt), `ToolbarTop`, `ToolbarBanner`, `UserInterface`, menu items (Button, Label, Panel, Path, Progress, Slider, Switch), `Logos` | `Debug*` and `SettingsDebugMenu` are developer menus |
| Drawing | `Visualizer` (draws the simulation's objects separately), `SpriteManager`, `SpriteSet`, `Sprite`, `SpriteVisualizer`, `TextureSet`, `TextureGroup`, `QuadBatch`, `StaticBatch`, `PrimitiveBatch`, `Font`, `FontLayout`, `Shader` | the simulation and the drawing are already separate classes in the original |
| Data reading | `BinXmlReader` (14), `FileHandler` (ExtractFile into ptree / bytes / string / lines), `LocalizationHandler`, `SettingsHandler`, `Variant` | |
| Sound | `AudioHandler`, `GameAudio`, `Audiolizer` | |
| Services | `StoreHandler`, `GameCenterHandler`, `MetricsHandler`, `ConnectivityHandler`, `MessageBoxHandler` | dropped |
| Other | `Randomizer` (MWC generator, section 9), `CheatHandler`, `DateTime`, `Timer`, `MathTools`, `StringTools`, `TinyThread` | |

## 9. Oracle feasibility (evidence B): it works

`tools/oracle/emu.py` loads the library at address 0 into a Unicorn ARM CPU (addresses equal the symbol
table), applies its relocations (26,980 in `.rel.dyn`, 278 in `.rel.plt`), points its 279 imports at Python handlers, enables the VFP unit,
and calls functions by mangled name. `tools/oracle/probe.py` ran these real functions end to end
(output kept in `build/probe_output.txt` and `build/probe_output_big.txt`):

| Function | Inputs | Result |
|---|---|---|
| `imf::Randomizer` constructor, `GetUint`, `NextFp`, `Next(int,int)` | seeds 1, 12345, 1356155130 (the seed in the developer log); 3,000 values each | identical to a Python model, value for value. The generator is Marsaglia's multiply-with-carry: `z = 36969*(z&0xFFFF) + (z>>16)`, `w = 18000*(w&0xFFFF) + (w>>16)`, result `(z<<16)+w`; initial z `0x159A55E5`, w = seed. `NextFp` = uint32 * 2^-32 in float32, `Next(a,b)` = `a + int(NextFp*(b-a))` |
| `Randomizer::NextNormalFp(10, 2)` | seed 7 | ran, using the library's own `logf` and `vsqrt` (polar Box-Muller with a cached second value) |
| `Simulator::GetFalloffFactor` | 3 modes x 5 ratios | identical to the model: none / linear clamped to 0..1 / 0 |
| `imf::CalculatePush` | 3 circle pairs | identical to the model |
| `BinXmlReader(data, size)` | `Menus/menus.bin` (18.6 s) and `Sprites/ingame.bin` (91.6 s, 44 MB guest heap) | the tree the original built has the same 79,191 / 374,709 node strings in the same order as `tools/binxml.py` |

What this proves: whole C++ objects with heap, gnustl `std::string`, iostreams and VFP floats run
correctly; floats come out bit-exact. What still blocks running **a whole level** in the oracle:

1. **Godot underneath.** Files come through `FileHandler::ExtractFile`, textures and sound through Godot.
   Plan: replace `FileHandler` methods and the texture/audio/GL entry points by Python handlers (the
   9 Heroes oracle did the same with `replace()`); the 120 static constructors in `.init_array` must run
   or the objects they build must be made by hand. Not tried yet.
2. **Building the object graph.** `Simulator` needs `World`, `Level`, `PathFinder`, `Camera`,
   `UserInterface`, `Player`, `TutorialSystem`, `SessionSystem`. Easiest route: let the original build
   them (`World(SystemComponents, mode, level)`), which needs point 1.
3. **Speed.** Not measured per instruction yet. The scene reader, a worst case of tiny string and
   stream calls, needed 92 s for 2.4 MB. Expect recordings of whole levels to be slow but workable, and a
   bot to be impossible in the oracle (the bot runs in the port). Hot C functions (memcpy, string compare) can be
   done in Python.
4. **Time step.** The original advances by the real frame time. The oracle and the port will both use a
   fixed 1/60 s, so they can be compared step by step; a real phone's timing cannot be replayed exactly.
5. **Python packages.** Unicorn 2.1.4 and Capstone 5.0.7 exist only in the 9 Heroes tool environment
   (`9heroes/project/build/tools/venv`), which the probe runs in place. This project needs its own copy
   (an install), see `DECISIONS.md`.

**Update, Phase 2 (2026-12-18): points 1-4 are solved for runs without player input.** All 118 game
and library constructors run; `tools/oracle/godot.py` stands in for Godot: memory, `FileAccess` and
`DirAccess` (the real Unix vtables with the slots that touch the disk replaced, reading `res://` from
`assets_original`, `user://` from `build/oracle_user`), `OS`, `VisualServer`, `AudioServer` (silent),
`Mutex`, `Thread` (a thread's body runs to its end when it is created, which keeps runs deterministic),
`PathRemap`, and `ImageLoader` (only the picture size is read; pixels are not needed). The original then
boots by itself through `AnthillMainLoop::init`, its logos, loading and menus, and builds `World`,
`Level` and `Simulator` the normal way. Speed: 180 s of level 11 (up to 27 creeps) recorded in 375 s, about half real
time; booting to the menus takes about 60 s. Found on the way: `_ctype_` in bionic is a pointer to the table, `pthread_once`
must really run its routine, and Unicorn only applies a hook to code translated after the hook was
added (`ctl_flush_tb()`). Point 5 is done (own `.venv`).

**Update, Phase 2 continued: player input works (evidence B).** A touch reaches the game like this:
`AnthillMainLoop::input_event` gets Godot's screen pixels (960x640), applies
`(p + Globals::GetInputTranslation) * Globals::GetInputScale` (scale 0.5, translation 0) and calls
`System::InputBegan/Moved/Ended(vector<fpVector2>)`, so the game works in a **480x320 logical screen**.
`InputHandler` turns the raw touches into a `GameInput` each frame (`PostUpdate`):

| GameInput field | Meaning | Rule (from `InputHandler::InputEnded`, `PostUpdate`) |
|---|---|---|
| +0x10 / +0x14 | tap | finger lifted less than 0.2 s after it went down, having moved 5 or fewer pixels |
| +0x1C / +0x20 | hold | finger down over 0.2 s, moved 5 or fewer pixels (this is what selects a trail) |
| +0x84 / +0x88 | finger down (drag) | every frame while touching; buttons press on it and fire on release |
| +0x90 / +0x94 | finger up | the frame the finger lifts |

`CustomGameInput` converts these points to world space with `World::ToWorldPosition`. Hit tests:
trail-menu `Button`s test an `imf::Polygon` (vertex vector at +0x14) at `Button+0x54`, kept in the
menu's own unscaled space (placed in the world as `Button::GetBounds`); menu `ButtonMenuItem`s
(toolbar, tutorial "next" = `button_close`, pause) test the polygon at `+0x34`, in screen space.
Trails: a drag that starts on the hive builds a `BuildTrail`; on release `Simulator::CreateTrailMenu`
opens the worker/soldier/spitter/cancel ring and the chosen kind walks it. A held trail shows
`button_delete`. Buying: `Simulator::TryBuyAnt` takes the cost (`CreepDefinition+0x50`) from the
player's food (`Player+0`, Player at `Simulator+0x18`) and adds a larva; every 5th larva of a kind
hatches a group and sends the tutorial signal `<kind>_bought` (worker 5 food, soldier 10). Food spots
are resources: aphids refill, a dead beetle's body runs out. The level is won when
`GameWonMenu` is built (`Simulator::UpdateGameWonData` runs every frame after "wavesDone"); losing
builds `GameOverMenu`. `tools/oracle/play.py` with `tools/oracle/scripts/level0.py` plays level 0 to the
won screen this way (details in PLAN.md progress).

## 10. Data versus code

| Data (read as-is by the port) | Code (rewritten from the machine code, then compared with the oracle) |
|---|---|
| unit, resource, upgrade numbers (`GameData`) | the 19 AI machines and their states |
| campaign maps, star tiers (`territories.xml`) | trail drawing, splines, retracting, trail menu, which ant walks which trail |
| levels: waves, decks, pre-spawns, tutorials, Infinity groups (`LevelData`) | path finding (quad-tree direction field), push between creeps, cell grid |
| level art and geometry: spawn rectangles, points, barriers (`levels.bin`) | spawn timing, deck rolls, Infinity point formulas and wave choice |
| sprite timelines, UI and menu layouts (`ingame.bin`, `menus.bin`, `loader.bin`, `logos.bin`) | damage, splash falloff, projectiles, evasion, death explosions |
| frame rectangles (`*.txt`), fonts, texts, sounds, music | scoring, stars, what each upgrade multiplies, unlocking |
| | menus' behaviour, tutorial flags and signals, camera, save format |

## 11. Engine recommendation: Godot 4.7.2

| Option | For | Against |
|---|---|---|
| **Godot 4.7.2, GDScript** | The method and tools of 9 Heroes carry over (fixed-step simulation, Original/HD switch, parity tests, release build); the binary is on this PC; imports WebP and BMFont `.fnt` directly; touch, pinch zoom and Android export built in; the 4.7.2 export templates, Android ones included, are on this PC (`9heroes/project/build/dl/templates.tpz`), as are the Android SDK (build-tools 34 to 37) and Android Studio | Flash-style timelines and the scene format need a converter (written in Phase 2); GDScript is slower than C++ for hundreds of creeps |
| Godot 4.7.2 with the simulation in C++ (GDExtension) | closest to the original's code shape, fastest | needs a C++ toolchain and an ARM64 Android build of the extension; slower to iterate; not needed unless profiling says so |
| A newer Godot 4.8 | newest | released 10 December 2026, still new; nothing gained |
| The original engine (Godot 0.99 era) | it is the original | no source, Android-only 32-bit binary; not an option |

Targets: **Windows PC** and **Android on the Galaxy Z Fold 6** (folded very tall, about 22:9, unfolded
nearly square, 120 Hz). The data already holds an iPhone (3:2) and an iPad (4:3) layout of every
screen; the port can choose by aspect ratio as the original's `Globals::GetScreenFormatMode` did, which
suits both Fold screens. The phone build is made here; installing it on the phone is the owner's step.

## 12. Tools of this phase

| Command | What |
|---|---|
| `python -I tools/unpack.py` | checks the APK hash, unpacks to `assets_original/apk`, marks read-only |
| `python -I tools/survey.py` | tag/attribute tables, languages, atlases, picture sizes (needs Pillow) |
| `python -I tools/binxml.py <file.bin> [depth]` | prints a scene file's tree |
| `<venv>/python -B tools/oracle/probe.py [--big]` | the oracle feasibility run (needs unicorn, capstone) |
| `<venv>/python -B tools/disasm.py <name or hex address>` | disassembly with call targets named |
| `nm -C --defined-only lib.so`, `readelf -sW lib.so` (msys64 binutils) | symbol lists in `build/so/` |
