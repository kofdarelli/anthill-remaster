# Simulation port: how it is checked, and what was found

The GDScript port lives in `game/` (Godot 4.7.2, project `game/project.godot`). It reads the converted
data from `data/` (`res://../data`), never the original files. Only the simulation exists so far: no
drawing, no menus.

## How to run the comparison

```
tools/port_replay.sh level11 180 6      # replay 180 s, a row every 6 frames, diff with the oracle
tools/port_replay.sh level11 40 1       # every frame (for compare_trace.py)
```

`game/tests/replay.gd` seeds the randomizer with the state the original has when `Level::Level` starts
(`rand_level_ctor` in `data/levels/<level>.json`, exported by `tools/oracle/export_level.py`), loads
the level, checks the spawn queue against the original's, and writes `build/port/<level>.jsonl` in the
oracle's recording format. `tools/diff_oracle.py` compares that with `build/oracle/<level>.jsonl` and
prints the first frame where anything differs.

When a creep goes wrong, trace it in the oracle and compare frame by frame:

```
.venv/Scripts/python -B tools/oracle/trace_creep.py level11 15 2470 build/oracle/level11.creep15.json
python -I tools/oracle/compare_trace.py build/oracle/level11.creep15.json build/port/level11.jsonl 15
```

The trace holds, per frame: the CreepSimulator / Simulator / PathFinder functions called with that creep,
the events its behaviour machine received, every random draw in the game with its caller, the creep's
raw 0x140 bytes and the shared randomizer's (z, w). The port writes its randomizer state into every row
too, so a draw made in the wrong place shows up on the frame it happens, before any creep moves wrong.

Labels: call label L and state label L + 1 belong to recording row L.

## Level 11 status (no player input)

**Identical to the oracle for the whole 180 s recording**: 1,800 rows, 39,458 creep rows, every id,
type, x, y, rotation, health and radius equal once rounded to the recording's decimals; the hive and
resource lists equal; two port runs give the same file (SHA-256 e600b1c1...). Where traced frame by frame
(creeps 9, 11, 12, 15, 19, 20, 21) the randomizer state is equal on every frame too.

What happens in it: firebeetles (HiveHunter) wobble towards the hive and attack it, ladybugs
(ResourceHunter) eat the aphid pool, the hive is destroyed in the update of row 4537 (75.6 s), the
remaining hive hunters switch to MoveRandomly, and from row 4539 the lost screen holds the game at
dt = 0.

## Findings (each checked against the oracle)

- **Update order.** `Camera::Update` (its shake) runs first, then `Simulator::Update`: the spawn pass,
  then every creep. A creep made in the spawn pass does not run its AI in that update, but it already
  pushes other creeps (creep 10, row 384).
- **One sprite draw per creep.** `Visualizer::EntityAdded` draws `Next(n)` for every new creep, also when
  the creep has a single sprite (`Next(1)`; the ladybug at row 960).
- **Aim does not move the shared randomizer.** `Simulator::Aim` copies the randomizer onto the stack and
  draws from the copy (the global (z, w) is unchanged across its two `NextFp` calls).
- **Camera shake draws from the shared randomizer.** A hit on the hive calls
  `Camera::SetShake(1.25 + 3.75 * clamp((damage - 2.5) / (100 - 2.5), 0, 1))` (fractions of the hive's
  maximum health). Each following frame the shake is multiplied by 0.9 (set to 0 below 1) and two
  `NextFp(-shake, shake)` are drawn. Drawing code that changes the simulation's random stream: the port
  must model it even without drawing.
- **Hives push creeps.** `FindCreepPushingCreep` takes the touching creeps from the cell grid (circles of
  radius x 0.65) and, when `CreepDefinition` byte +0x11 is set, every hive as a circle of radius 35 and
  mass 7. The candidate with the smallest distance / mass wins; a far hive usually wins and cancels the
  push (row 2490: creep 11 is not pushed by creep 9 standing next to it).
- **Behaviour machines.** Instruction functions return 1 to run the new state in the same update. The
  graphs are built in code (`CreepSimulator` constructor), most string literals are not visible to a
  static scan, so transitions are taken from traces (the event log in `trace_creep.py`).
- **The lost screen freezes the game.** From the second update after the hive's destruction the game
  passes dt = 0 (as during the start overlay): positions, timers and the randomizer stand still while
  the AI still runs (TurnLeft with a zero step).
- **MoveRandomly.** `RandomDirector` = `WobblyDirector` without the straight move: movebeat
  NextFp(0.7, 1.2), then Next(0, 2): 0 turnLeft, 1 turnRight. A creep that lost its hive in `Attack`
  runs it twice on entry (its first turn event starts the sub-machine over; creep 9), one that lost it in
  `MoveTarget` once (creep 21). Taken as observed: the cause is probably the machine nesting.
- **Health fields.** `+0x48` is the maximum, `+0x4C` the current health (`Simulator::HitTarget` lowers
  `+0x4C`; the hive warning shows `+0x4C / +0x48`). The recording's columns are in that order.
- **Float maths.** `sinf`, `cosf`, `atan2f`, `fmodf` in the original widen to double, call libm and round
  back; `F32.sinf` and so on do the same. Every float operation is rounded to float32 (`F32`), and
  `vmla` / `vmls` are two roundings (multiply, then add), not fused.

## Level 0 status (player ants, fed the oracle's commands)

`tools/oracle/play.py` recorded the touches of a won level 0 game (exact float32 touch points);
`tools/oracle/replay_play.py level0` replays them in the oracle and logs per row the simulation events
(ConstructTrail with the trail's spline dump, TryBuyAnt, CancelCreepTrail / CancelBuildTrail with the drawn
length, SelectTrail, CreateCreep, KillTarget, AddScore, AttachCreep, Signal, every Entity made), the
tutorial's step and flags, and the build / selected trail. `--trace id,id` adds the CreepSimulator calls,
machine inputs and raw bytes of those creeps.

The port does not read touches yet. `game/tests/replay_play.gd` turns the oracle's log into commands
(the tutorial step and flags, trail construction and cancelling, buying, selection, and the ids taken by
interface entities) and runs the simulation with them:

```
.venv/Scripts/python -B tools/oracle/replay_play.py level0            # oracle -> build/oracle/level0.replay.jsonl
Godot --headless --audio-driver Dummy --path game -s res://tests/replay_play.gd -- level0 10680
python -I tools/compare_play.py level0                                 # first divergence, with context
Godot --headless --audio-driver Dummy --path game -s res://tests/spline_check.gd   # splines vs oracle dumps
```

Matches the oracle on all 10,680 frames, through the won level (ids, positions, rotations, health, random state, food,
score). Ported for it, each step checked on the frame where it first mattered:

- Trails: Catmull-Rom `Spline2D` with its arc-length table, the CreepTrail side path (out 8 to the left,
  a 9.6 turn point, back on the right), GetClosestPointOnPath, the hive's spawn loop over its trails in
  boost hash order, the build trail (PostUpdate start, blocked by tutorial flags or a selected trail;
  a drawn one retracts for 0.2 + 0.7 x clamp((len - 100) / 2400) s when cancelled), CancelCreepTrail.
- Workers: FollowPath / SkipPath / ResumePath, FindResource (ResourceDefinition kinds as `Load` decides
  them), GatherResource (bite a pool, walk to a piece's place), AttachCreep and worker_groups carrying
  pieces along their outline (`data/bodies.json` `_outlines`), CarrySpeedMultiplier, ReturnAnt (food,
  score, score floaters), the 0.25 s statebeat and fleeing from any state (FindEnemyToFleeFrom, Flee,
  then back to the interrupted state).
- Soldiers: FindPreferredEnemy (FindPreferredTargetCreep with group masks and preferred types from
  `data/creep_defs.json`, candidates in the cell system's order: 256 x 256 cells, row, column, group bit,
  arrival in the cell), Attack. FindResource walks resources in the same cell order.
- Fights: HitTarget on creeps (evasion, half damage for acid/armoured, bomb/shell, bite/base,
  wasAttacked / hasAttacker, CallForBackup, fightsplat effect), KillTarget (ScoreOnKill, body, death and
  remains effects), HiveHunter's FindAttacker, termites (HiveHunter plus FindPreferredEnemy on each
  heartbeat), food bugs (MoveRandomly).
- Nested machines: HiveHunter's MoveWobbly part (WobblyDirector, MoveTarget, TurnLeft/Right) is a
  sub-machine that keeps its own state. FindClosestHive -foundHive-> resumes it where it was left (termite
  738, row 8377: MoveTarget -targetLost-> FindClosestHive -foundHive-> MoveTarget, no new WobblyDirector
  draw), and it takes its movebeat (back to WobblyDirector) while the creep is in another state (firebeetle
  758 after killing soldier 789, row 9573). Termites: the outer Attack's targetLost goes to
  FindPreferredEnemy and, when it finds nothing, back into the hive-hunting part with the creep's target
  unchanged (+0x78 still the dead enemy, which `FindPreferredTargetCreep` then does not count as a hive
  attacker: soldier 782, row 8543); the hive part's own Attack on the hive takes heartbeats
  (FindPreferredEnemy, row 9333), the outer Attack does not.
- Body parts get their angle wrapped into [0, 2 pi) (a worker_group copies its piece's angle; row 10129).
- All waves done: `Simulator::Update` starts with `AllWavesDone()` (SpawnSystem::GetTotalTimeLeft <= 0,
  not Infinity mode); then the whole update runs with dt = 0 and ends with the tutorial signal
  "wavesDone" (row 10477, the won screen of level 0).
- Pushing skips ants in groups, pairs that are both out on trails and killed creeps; a mass-less
  worker_group touching a creep cancels its push (CalculatePush gives it ratio 0); creeps made or
  killed in this update are not found by lookups.

## Level 0 from the touches

**`tools/play_compare.sh level0 100000 touches --cam` gives MATCH on all 10,680 frames with no command fed**:
the recorded touches go through the port's own input layer (InputHandler, World::Input, toolbar, tutorial
menu, Simulator::Input with the trail menu, the delete button and the trail drawing), and the simulation,
tutorial, camera and the oracle's drawing calls are equal on every frame. Layers, in the original's frame order (touches are handed to `System::Input*`
between frames; the next `System::Update` runs `World::Input(gi)` before `World::Update`, then
`InputHandler::PostUpdate`):

| layer | port | status |
|---|---|---|
| TutorialSystem (steps, flags, typed message, timers, next button) | `game/sim/tutorial.gd` | matches on all 10,680 frames (step, flags, waiting flags, clock, typed characters) |
| InputHandler (tap, hold, slide, pan, pinch) | `game/sim/input_handler.gd` | camera matches to frame 788 |
| Camera (SetTranslation clamps, fling, pinch zoom, focus glide, matrix and inverse) | `game/sim/camera.gd` | matches to frame 788 |
| World::Input ("scrolled", "zoomed", Freeze* flags) | `game/sim/world.gd` | tutorial matches with these signals made by the port |
| Simulator::Input / TrailSimulator::Input (drawing, edge scroll, selecting) | `game/sim/trail_sim.gd` (`input`, `active_trail_input`, `release_trail`), `Simulator.input` | drawing calls (ActiveTrailInput, AddSubdividedPoints, AddPoint, ResumeDraw, ReleaseDraw, CreateTrailMenu) equal to the oracle's, float for float, to frame 824 |
| trail menu, delete button (Button), toolbar and tutorial next button (ButtonMenuItem), tutorial panel | `game/sim/ui_buttons.gd`, `Simulator.create_trail_menu` / `_interface_input`, `GameWorld._user_interface_input` / `_tutorial_input` | match on all frames; hit areas from `data/ui.json` (below) |

Check with the oracle's input log (`replay_play.py level0 --input` writes `build/oracle/level0.replay_in.jsonl`
with the camera floats +0x00..+0x7c as `cam`, the GameInput bytes as `gi` when TrailSimulator::Input runs,
and the drawing calls ActiveTrailInput / AddPoint / AddSubdividedPoints / ReleaseDraw / ResumeDraw /
RemovePoint / ReleaseTrail / CreateTrailMenu / SetFocusTarget): `tools/play_compare.sh level0 100000 touches --cam`.
In touches mode the replay feeds no commands (`FEED_IN_TOUCHES` in `tests/replay_play.gd`).

Findings:

- TutorialSystem: the transitions map is a boost::unordered_map copied with 5 buckets (iterated with
  `Simulator.boost_order(keys, 5)`); a matched signal is erased and the loop repeats until none matches;
  the signal set is cleared on NewState. Flags: Enable 0, Disable 1, ThisStep 2, Trigger 3, Start/End
  default -1; waiting flags start counting once the message is typed (or at once with a Start), active
  flags count End down. The message is typed at 50 characters/s once the step clock reaches 0.5 (length =
  UTF-8 bytes of `data/text/en.json`, made by `tools/convert_text.py` from the original's Language csv);
  the panel slides 4/s, a character change slides out and in. "done" clears to the initial step. Input
  signals are handled in the same frame, the simulator's in the next. SelectTrail signals
  "trail_selected" after its own ClearSelectedTrail; ClearSelectedTrail signals "trail_deselected" only
  when a trail was selected (this was the divergence at frame 1069).
- InputHandler: the tap movement is the sum over moves of the distance from the touch point; a hold fires
  on every frame from 0.2 s on; PostUpdate clears tap, hold, slide, pan, up and the pinch centre delta.
- Camera: the matrix is zoom and translation (origin - position - origin x zoom, rounded to whole pixels
  when free and not flinging); ToWorldPosition uses its inverse as of the last UpdateTransform (so the
  input of a frame sees the previous frame's camera). SetTranslation keeps the view in the level rect
  (PathFinder::Init's rect) with margins 0.1, but 0.2 at the top edge. A fling decays by 1 - 8.5 dt and
  stops under 0.5. The focus glide (tutorial CenterCamera) zooms first (step (2.2 - 2.2 (1-2|dz|)^2 + 0.2) dt),
  then moves with (620 - 600 (1-k)^2) dt, k = min(dist x 0.005, 1), unclamped (mode 1), and goes free
  when within 1.5 steps. The shake offset (Simulator's camera shake draws) is part of the matrix.
- Camera::Update runs between the tutorial update and the simulation (Simulator.update calls
  `camera_update`), with the frame's time; the build trail's reach (48 / zoom) uses the zoom after it.
  InputHandler::PostUpdate gets the fixed 1/60 s.
- All float literals must be the float32 values (0.7 is 0.699999988...): a double 0.7 made the fling
  velocity 1 ulp off.

### Trail drawing (ported)

Read from the decompile and checked against the oracle's `--input` log. `tools/play_compare.sh level0 100000
touches --cam` also compares, per frame, the drawing calls the oracle logs (names and float32 arguments) with the
port's events of the same names. In touches mode the replay no longer feeds CancelBuildTrail, SelectTrail,
ClearSelectedTrail and "trail_menu_shown", and ConstructTrail takes the port's own build trail (its points plus
its end point). Notes from porting it:

- Address note: the Ghidra listing (`build/decompiled/game.*`) is 0x10000 above the emulator's addresses
  (`tools/disasm.py`, `emu.Emu`): ShouldDisableMainTrail is 0x39f6ec in Ghidra, 0x38f6ec in the emulator. String
  literals: `E.r32(lit - 0x10000) + base - 0x10000`. ShouldDisableMainTrail = HasFlag("FreezeSimulatorInput")
  or HasFlag("DisableNewTrail"); TrailMenuResult("cancel") signals "trail_menu_cancelled" and cancels the build
  trail, a kind signals "trail_menu_done" and ConstructTrail(kind).
- The BuildTrail constructor's AddPoint (the hive) is in the oracle's log on the StartTrail frame.
- TrailSimulator::Update, after the build trail's retract: ShouldDisableMainTrail -> ClearBuildTrail; else a
  build trail that was once long (+0xa1) but is short again (+0xa0) and released (state 1) is cancelled. Then
  DisplaySelectedTrailInterface (the delete button, a new interface entity whenever the selected trail has none).
- PostUpdate sets the build trail's +0x2c to GetInvCamZoom() = 1 / Camera+0x30 every frame, also right after
  StartTrail.
- CancelBuildTrail: retract (RemoveTrailInterface, +0x30) when the spline's last length is >= 0.01, else
  ClearBuildTrail; ResumeDraw and ClearBuildTrail also remove the trail menu (RemoveTrailInterface, Trail+0x84).

- Frame order: `Simulator::Input(gi)` = CustomGameInput (down / up / tap / hold positions through
  `camera.to_world`, i.e. the previous frame's matrix); unless all waves are done, the interfaces at
  Simulator+0xac (trail menu buttons, the selected trail's delete button) get it first (TrailMenu::Input
  asks each button; only a hit on a button consumes); else `TrailSimulator::Input`; then TryOrderAirstrike.
- `TrailSimulator::Input` (0x390794; asm in build/trailsim_input.asm): returns 1 (consumed, so no camera pan)
  as soon as the first part handles the touch, else goes on to the hold part.
  1. If a trail is selected (+8) and this is a tap: ClearSelectedTrail, ReleaseTrail, return 1.
  2. No build trail, or a hold-select pending (+0xc), or the build trail retracting (Trail+0x30): ReleaseTrail,
     go to the hold part.
  3. Build trail drawing (BuildTrail+0xb4 == 0): finger down -> ActiveTrailInput(finger - offset +0x88),
     then edge scroll: e = ToScreen(GetEndPoint()), m = max(|e.y - 160|, |e.x - 240| / aspect); past
     110.4 (= 480 x 0.23) and not FreezeScroll, ApplyTranslationDelta(min((m - 110.4)^2 x 0.0016, 5) x (e - centre) / m);
     return 1. Finger up -> ReleaseTrail, hold part.
  4. Build trail waiting (+0xb4 == 1) and down or tap within 48 / camera zoom (Trail+0x2c, set by PostUpdate
     to 1 / zoom) of GetEndPoint(): when down, offset = finger - end point, ResumeDraw (state 0),
     RemoveTrailInterface, return 1; a tap returns 1 after ReleaseTrail.
  5. Hold part: on a hold (or while still down after one, +0xc set) remember the point (+0x10) and select the
     nearest CreepTrail (not retracting, +0x88) whose spline's closest point is within 24 (squared < 576):
     SelectTrail(point, trail), CancelBuildTrail, return 1; none found: ClearSelectedTrail, return 1.
     Otherwise +0xc = 0, return 0. (A hold fires every frame, hence SelectTrail on frames 1069-1081.)
- `ReleaseTrail`: only while drawing: ReleaseDraw (state 1); if the trail is long enough (+0xa0 clear)
  the tutorial gets "trail_menu_shown" and Simulator::CreateTrailMenu opens at GetEndPoint(); else
  CancelBuildTrail.
- `ActiveTrailInput(p)` (0x3a0154): (a) push p out of obstacle polygons (PathFinder+0xc, 0x40 bytes each;
  level 0 has one, 25 points) when the segment last point -> p crosses one; (b) ActiveTrailClampPoint: once
  clamped (+0xa2) the point stays the clamp point (+0xa4); with 3+ points, if p comes within 10 of an
  earlier segment (squared < 100) or the segment last -> p crosses one (all but the last segment), clamp to
  the last point; when clamped and the last point is more than 5 from +0xa4, stop here; (c) with 2+ points,
  if the drag turns away from the last segment by more than 1.335177 rad (+1e-5, GetSmallestAngleDelta of
  the two GetAngle directions) and the line second-last -> p is clear of obstacles, RemovePoint; otherwise
  if p is 32 or more from the last point and not clamped, AddSubdividedPoints(p): points every 32 along
  last -> p, int(length x 0.03125) of them (x = last.x + i x dir.x x 32), none and stop if the line hits an
  obstacle; (d) Trail::CreateSpline(points + [p]); +0xa0 (too short) = no point farther than the hive radius
  (Hive+0x44, StartTrail's third argument) from the first; +0xa1 once long.
- BuildTrail(pos, id, min length): state 1, +0xa0 = 1, first point = the hive. GetEndPoint = the spline's
  point at (last table length - Trail+0x38) when that is positive, else the trail's position. The CreepTrail
  that ConstructTrail makes uses points + [end point] (the oracle's TrailDump "input").
- Oracle check: `ActiveTrailInput`, `AddSubdividedPoints`, `AddPoint`, `ResumeDraw`, `ReleaseDraw`,
  `CreateTrailMenu` events of `build/oracle/level0.replay_in.jsonl` (no RemovePoint happens in level 0).
### Buttons and menus (ported)

`replay_play.py level0 5200 --input --ui --out build/oracle/level0.replay_ui.jsonl` logs every Button::Input and
ButtonMenuItem::Input call while a finger is down, lifts or taps (object, name, the GameInput, the polygon)
and the TutorialMenu's animation and label area; `tools/oracle/export_ui.py` turns it into `data/ui.json`
(git-ignored, like the other exports). The polygons come from the sprite scene through the sprite system; the port now builds them from
`Sprites/ingame.bin` itself (`UiLayout`, see "The sprite scenes"), and `data/ui.json` only serves as the check.

- World::Input asks UserInterface::Input, then TutorialSystem::Input, **before** the FreezeAllInput check
  (the next button works under FreezeAllInput); either one consuming skips the pinch, the simulator and the
  pan.
- Button::Input (world points, CustomGameInput): a finger that just came down (or a pressed button) on the
  polygon presses it and is consumed (a disabled button consumes without pressing); while pressed every
  input is consumed; lifted on the polygon it fires. ButtonMenuItem::Input (screen points): hidden
  (+0x44 = 0) or disabled (+0x50) items take nothing; it also fires on a tap on it without a press.
  Polygon::Intersects: even-odd rule, points at pos + scale x point (rotation 0 in all of these).
- Trail menu (Simulator::CreateTrailMenu at the trail's end point: the TrailMenu and four Buttons, five
  entity ids): TrailMenu::Input asks soldier, cancel, spitter, worker in that order. Each polygon sits at the
  menu's point + (0, -1), (0, 1), (1, 0), (-1, 0) (not scaled) with scale 1 / camera zoom (2 at zoom 0.5,
  frames 1529 and 1605); the points are ring wedges of radius ~13..60. Their last bits differ slightly
  between menus (the original rotates the sprite's polygon per instance); the port uses the first menu's.
  A kind the toolbar has disabled gives a disabled button. Firing -> TrailMenuResult(name).
- Delete button: TrailSimulator::Update ends with DisplaySelectedTrailInterface: the selected trail's button
  (one entity) at (hold.x, hold.y + (1 / zoom) x -36) (constant read from the library), made when the trail
  has none; ClearSelectedTrail destroys it, so holding (SelectTrail every frame) makes a new one each frame
  (frames 1069-1081). Firing -> CancelCreepTrail(trail).
- Toolbar: screen squares 50 wide at y 270.975..320.975 (worker x 267, soldier 317, spitter 367, bomber 417),
  firing -> Toolbar::OnBuyAnt -> TryBuyAnt. Taken as observed: no input while HideToolbar; a kind is disabled
  until enabled (worker from the start, others by EnableUnitType).
- Tutorial menu (TutorialMenu::Input): only while its animation is 0 (idle). The intro takes 21 updates after
  TutorialMenu::Enable (enabled in update 115, idle at the input of frame 136; again 4789 / 4810); Disable
  stops input at once. Its next button (button_close, x 421..551, y 40..70) is visible while next_enabled();
  then the label background area (3.05e-05, 0, 515, 72) takes a tap in it, or a finger down that just came
  down in it (or was captured, +0xa8). In level 0 it was the same rect on every touch, so the port uses it as
  a constant; it comes from the message's sprite and may differ elsewhere. This is what swallowed the tap at
  frame 1406 (244, 52), which reaches neither the trail menu nor the trail simulator.

What each divergence was on the way: frame 825 (the menu tap restarted drawing: no menu buttons yet), 1069
(the oracle logs SelectTrail with the trail id). The intro length was found from the oracle's animation log.

## The sprite scenes (ported: `game/scene/`)

`SceneFile.open("Sprites/ingame.bin")` reads a `.bin` scene as SpriteSet::Create does (Ghidra 0x326ddc,
ReadTransform 0x3254cc): a flag byte (1 = compact), then nodes `name\0` + u16 child count, depth first. Node 0 is
the SpriteSet (Width, Height, FrameRate); every other top-level node is a SpriteDefinition: Id, Name,
LinkageName, OffsetX/Y, FrameCount, Duration, Width, Height; Instances (InstanceName, DefinitionName, Depth,
X, Y, Rotation, ScaleX/Y, StartFrame, EndFrame, R, G, B, A, Visible, then one key transform per frame: StartFrame,
EndFrame, Position, Scale, Rotation, RGBA, Visible); Labels (frame -> name); Sounds; Shapes (Type, Data, Name,
key transforms). Positions and shape data are divided by the content scale 2 (Globals::GetHiResContentScale);
a key's position is added to the instance's (the menu intro keys move a base by 0..150). A bitmap symbol
(`$sym_N[4444]`, or `$sym_N` for the [8888] sheet) is a frame of a sheet; its OffsetX/Y / 2 is the quad's
top-left corner.

`UiLayout` builds from `ingame.bin` what `data/ui.json` used to hold (`game/tests/ui_layout_check.gd` compares
them): the trail menu buttons (symbol `trailmenu`), the delete button, the toolbar buttons (symbol `ui`, frame
of label "iphone", root at the screen centre 240, 160), button_close (menu `menu_popup`, root 240.0000305 =
ScreenSize / 2 - translation / scale; the TutorialMenu constructor moves it to NormalizedScreenSizeX (481) - 32)
and the tutorial panel's label area (label_popup_bg's bounds). Differences with the export: offsets equal,
polygon points within 4.2e-05; all three checks MATCH without `data/ui.json`.

Oracle screen globals: NormalizedScreenSize 481 x 322, ScreenSize 480 x 320, ScreenTranslation
(-6.1035e-05, 0), ScreenScale (2.0000002, 2.0), content scale 2.

## Drawing (started: `game/draw/`)

**Evidence.** `tools/oracle/draw_frames.py level0 300,1500,5000,10400` replays the recorded touches and, on the
chosen frames, calls System::Draw with hooks on the batch layer: QuadBatch::Begin (view), QuadBatch::Draw /
AddEntry (texture path, Color4B, source rect in content units, origin, flags, model 4x4, AddEntry's matrix =
content scale x view), StaticBatch::Render (the level art recorded by StaticBatch::Draw at load),
TextureFill::Draw (the backdrop), PrimitiveBatch rects, FontLayout. Texture paths come from hooking
imf::Texture's constructors during the boot (the `setup` callback of `boot.Game`). Output
`build/oracle/draws/level0_<f>.json`; `tools/render_draws.py` paints one with the original sheets.
TextureFill::Draw's Color4B arrives **by address** (Level::DrawBackdrop passes a static white); the first dumps
held the address and painted the ground dark.

**World::Draw order** (oracle frame 1500): backdrop fill (Backdrops/dirt01, tiles of its pixels / 2 world
units) -> static batch 1 (the level symbol's `ground` layer, view = world view) -> world quads (hive `anthill`)
-> creep trails (Visualizer::DrawCreepTrailsInternal: path_dot_<kind>, colour 0xb4b4b4b4, 4 x 4, a dot every 10
units from the hive) -> world quads (resources, creeps) -> static batch 2 (the parallax layers) -> build trail
(path_dot, white; end marker $sym_356 of the [8888] sheet centred on the end, 1 / zoom big with a small pulse)
-> health bars (PrimitiveBatch) -> interfaces (trail menu, delete button: scale 1 / zoom) -> floaters ->
tutorial panel (a PrimitiveBatch mask, then menu_popup: magnifier, the character's close-up, typed message) ->
toolbar (`ui`: wave bar, unit buttons, labels) -> top ui (pause) -> toolbar banner mask.

**Parallax.** The second static batch's view is (-camera centre, z = -161 / zoom) and its entries carry the
layer's depth (`parallaxN` -> N: 0, 20, 35, 50; ground 1). The projection is System::UpdateProjection's (0x1fb14c):
a perspective matrix (H/W, 1, -1, w = -z) on the real 960 x 640 screen with y flipped, so an entry lands at
(240, 160) + (p - c) x 160 / (161 / zoom - N) screen units (160 = H/2 = 320 pixels; the old inferred 161 and
centre 239.5 were near misses).

**Port.** `Visualizer.build(world, level, frame)` makes the same draw list from the port's state;
`game/tests/draw_frames.gd` writes it for chosen frames (`build/port/draws/`); `game/main.tscn` runs level 0 live
and `Painter` draws the list in the window. Measured against the oracle (`python -I tools/compare_draws.py`):

- level art: 64 ground + 70 parallax entries, as the oracle's; backdrop, hive, ground equal.
- creep and build trail dots: same positions to the last digit (dots while l + 10 < length); the oracle draws
  the trails in another order.
- trail menu (button states idle / inactive from the enabled kinds, the soldier's tutorial arrow from
  BlinkTrailMenu's Target) and toolbar buttons: same quads and matrices (button states: idle / disabled;
  arrows from BlinkToolbar's Target). Label text: within 0.5 units (BMFont: pen advance (xadvance - 1) / 2,
  space (xadvance + 1) / 2, line breaking measured with the full xadvance, lines centred in the field's bounds,
  titles right-aligned, values left, counts centred, prices on the box's bottom; the "+" of a price is in the
  button art).
- wave bar: exact (width = 119 x (spawn clock - wave start) / wave length, colour below); score label
  exact when the tutorial panel is down.
- tutorial message: same glyphs and lines (white_small, 363 wide, centred in the 65 high box).

**Sprite clocks** (`game/draw/sprite_clock.gd`, SpriteSimulator::UpdateSpriteInternal 0x32e07c). Every Sprite
node keeps its own clock: playing (+0xe4) adds dt x speed (+0x84) to its time (+0x64); frame (+0x70) =
floor(time / (1/60)); past its last frame (+0x74, the largest child end) it stops (play once, +0xe6; done +0xe5)
or starts over with time = fmod(time, (last + 1) / 60); a node whose last frame is 0 does not advance. Then the
visible children whose frame range holds the node's frame are updated, in reverse order; children out of range
keep their time. A new sprite does not play; PlayAll starts the whole tree. Per entity (Visualizer::EntityAdded,
UpdateGameObjects): the hive stands still; a resource plays (PlayAll, once with SpritePlayOnce); an effect plays
(fightsplat once); a creep's root is held on its animation label's frame and the label's clip (the first child
in range) plays looping, once for attack_once, at the creep's speed for walk. `tools/oracle/sprite_probe.py`
dumps the original's trees; `tools/compare_anim.py` sets the labels side by side.

**Creep animation** (Creep+0x148 StateMachine, label +0x164, speed +0x134; drawing only, no random draws). The
first state is idle. CreepSimulator::UpdatePositionAndRotation triggers "idle" (MoveSpeed <= 0, step <= 0, or
arrived and not turning) else "walk" at speed step / (MoveSpeed x dt), for the group's ants too;
Simulator::AttackTarget triggers AttackAnimation ("attack") in the warm-up and fire branches. Level 0: the
port's 1275 label changes equal the original's.

**Draw order.** Visualizer::Draw(group) sorts the group's game objects by Entity+0x28 (creeps HeightPriority,
resources -0.1 when made and the carrier's + 0.1 while carried: Simulator::UpdateResource), ties within 1e-5
by id; then it walks the effect objects in the order of a boost::unordered_map keyed by id (bucket order, each
bucket's newest first, rehash moving old buckets in order: `game/draw/hash_order.gd`; 53 buckets at frame
10400). The frame-1500 "colourful bug instead of an orange ant" at (580, 330) was the spitterbeetle body part
carried by worker_group 55: drawn last, above its carriers, because of the + 0.1.

**Effects.** KillTarget: DeathEffect in the air group (plays once, DeathEffectScale), RemainsEffect in the dirt
group for 90 s, each at angle NextFp(2 pi); HitTarget on a non-player creep: fightsplat (air, once). Simulator
removes a played-once effect when the Visualizer marks its sprite done, a timed one when its time runs out. A
timed effect fades: sprite rgba = time left (before this frame's decrement) / 90. Colours become Color4B by
truncation (0.63 -> 0xa0).

**Creep trails.** A cancelled trail retracts (RetractTrail: (0.2 + 0.7 x clamp((length - 100) / 2400)) s) and
is dropped once retracted and walked by no creep; the port's extra 11-dot trail at frame 1500 was one.

**Build trail marker.** The "handle" sprite at the end point, 1 / zoom big, held on "idle" while the finger draws
and "active" (a looping pulse clip) while it waits (Visualizer::UpdateBuildTrails).

**Wave bar colour.** Toolbar::Update sets it: (0.63, 0, 0) = 0xff0000a0, red; past 85 % of the wave it pulses,
v = 0.5 + 0.5 sin(10 t), colour (v + (1 - v) x 0.63, v / 4, 0): orange (1, 0.25, 0) at the peak. t is
UpdateInfo+4, the time since the game booted: (boot frame + 1) / 60 (the oracle logs 4.58333 at boot frame 274; a
second call per frame gets junk). Level frame 0 is boot frame 316 in `tools/oracle/draw_frames.py` (found by lining
up the floaters: the oracle's first "5" appears at boot frame 2036 = level frame 1720), so the port uses
t = (frame + 317) / 60 (`Visualizer.BOOT_FRAMES`); the colour at 10400 is now equal. `draw_frames.py` now writes the
boot frame into each dump ("boot").

**Hidden toolbar.** Under HideToolbar the original still draws the toolbar's 12 text fields, in colour 0
(transparent), and none of its sprites; the port does the same.

### The full draw list (2026-12-18)

`python -I tools/compare_draws.py level0 <frames> --full -v` (or `tools/port_draws.sh level0 <frames> -v`, which
dumps the port first) compares **every op**: fill, statics, each QuadBatch::Begin (its caller and view), each quad
(texture, source rect, colour, flags, model incl. z, AddEntry matrix), PrimitiveBatch begins and rects, font marks.
pview is compared by presence (the tutorial's is an uninitialised stack matrix in the original). Ops are lined up
with difflib; a frame is EQUAL when all line up and no number differs by more than 0.01 (plus 2e-6 x its size, the
float32 rounding of large coordinates). The oracle dumps also carry `menu` / `label` marks (AbstractMenu::Draw,
LabelMenuItem::Draw: the item's names), skipped by the comparison.

**World::Draw** (decompile at 0x2bbe..): fill; static ground; Begin(world view) group 0; Begin CreepTrails (first
pass); Begin group 1; static parallax; Begin (DrawShadows, empty); **Begin(identity view, the parallax effect)
group 2 (air)**: its quads have model z = 1 and AddEntry's matrix is the perspective P = [320,0,0,0, 0,320,0,0,
-480,-320,-1,-1, -320 cx + 480 D, -320 cy + 320 D, D, D] (c the camera rect's centre, D = 161 / zoom): a quad
lands at pixel (P (x, y, 1, 1)).xy / (D - 1); Begin(identity) group 3; Begin CreepTrails (second pass); Begin
BuildTrails; PrimitiveBatch (world view) DrawBars; Begin Interfaces; Begin Floaters with a font mark per floater;
TutorialSystem::Draw; UserInterface::Draw.

**Health bars** (Visualizer::DrawBars 0x2c6d34): the game objects map in its walk order; an entity whose bar kind
(+0x38) is 1 (red: the hive, enemies) or 2 (green: resources; the player's ants have 0) with max health > 0 and
health / max < 1: a black rect (x - 0.75 r, y + 0.75 r, 1.5 r, 2) and over it the coloured part, health / max of
the width (r = the bounds radius: hive 60, aphid pool 24, enemies 16).

**Floaters** (Simulator::CreateFloater, Visualizer::UpdateFloaters / DrawFloaters): 1.5 s, rising 5 units / s, scale 2,
the text is the plain number ("5", "2", "10"); a delivery's floater stands at the hive (ReturnAnt passes the home
hive's position, not the ant's). Laid out once with CreateSimpleLinear (white_small_bold, rect 0,0,480,320, top
left), drawn centred: matrix scale s, (pos.x - b.x - b.w s / 2, pos.y - b.y - b.h s / 2), b the layout bounds.
Alpha from k = 1 - left / total: 5k up to 0.2, 1 up to 0.6, then 1 - ((k - 0.6) x 2.5)^2; colour white x alpha.
These are drawing state only (the floater ids were already taken; the checks still match).

**Fonts** (`game/draw/bmfont.gd`, checked by `game/tests/font_check.gd` against `tools/oracle/font_probe.py`: 356
layouts of all 8 fonts, 0 differ): page rect, size and offsets / 2 as floats; advance = int(xadvance / 2); line
height = int(lineHeight / 2); a missing code uses the file's first glyph; the pen moves by int(pen + advance +
kern); CreateMultiline wraps at the last space (popping the placed entries), lines while y + lh <= rect.h;
CalculateBounds skips zero-size glyphs (spaces). Align: x per line, y for the block; the layout keeps its raw
bounds (+0xc). This removed the 3-8 unit label offsets and the zero-size space glyph difference.

**LabelMenuItem** (Draw 0x29b660, SetText): SetText(text, align, line align) lays the text out in the item's
box; Draw aligns it again in (0, 0, box size) and draws through (lb.w / 2 - lb.x + box.x - lb.w s / 2, same in y),
s = +0x48, after a Begin(identity) and a font mark. SetText alignments seen (oracle log): counts 0, titles 3
("wave", "Food:", "Score:"), values 7, prices 6, tutorial text 7 (typed: the first n entries), banners 0.

**Menus' quads**: an AbstractMenu draws with Begin(identity), AddEntry = screen x 2; each bitmap quad's model z is
its instance's depth (1; the tutorial close-up 3), and the QuadBatch flag 4 marks quads drawn by a menu item
(button_*, progress_*: the toolbar's buttons and wave bar, the trail menu) - not the menu's own sprite, not ui_top.
Effects' quads also stand at their depth (splat marks z = 1); game objects' at 0.

### Menus (ported: `game/draw/menu.gd`, 2026-12-18)

`GameMenu` is imf::AbstractMenu with its SwitchMenuItem; evidence from `tools/oracle/menu_probe.py` (every
StartAnimation, PlayOnce, GotoAndStop, SetVisible and the menus' whole sprite trees on chosen frames:
`build/oracle/menus/level0.events.jsonl`, `level0_<f>.json`).

- **Construction** (AbstractMenu 0x33d1cc): the menu's sprite tree at ScreenSize / 2 (240, 160), the root held
  (GotoAndStop) on the screen format's label "iphone" when it has one; the switch sprite (+0x64) is the root's first
  child in range there (menu_popup_iphone, ui_iphone) or the root itself (ui_banner, ui_banner2). The switch gets
  Sprite+0x6c: SpriteSimulator updates **all** its visible children, in range or not, so the idle, intro and outro
  copies of the content run the same clocks. The SwitchMenuItem starts with animation 3 and hides its sprite: nothing
  under it runs before the first StartAnimation.
- **StartAnimation(n)** (0 idle, 1 intro, 2 outro): shows the switch, GotoAndStop on the label, for 1 and 2 the
  last child in range plays once from frame 0; then the subclass's Update with time 0.
- **Update**: the tree's clocks, then the switch item: when its last child in range is done the intro becomes idle
  (no zero update) or the outro ends (+0x68: TutorialSystem::IsActive goes false).
- **Order in a frame**: a menu is updated (UserInterface::Update, or TutorialSystem::Update's first call) before
  anything shows or hides it in that frame; a StartAnimation at frame F gets its first time step at F + 1 (counts:
  tutorial intro 115 -> idle 135, banner intro 6877 -> idle 7014, its outro from 7015). Menus run on the World's
  frame time, which is 0 while the loading menu holds the game (level frames 0..54).
- **TutorialMenu::Update** (0x319510) reads the tutorial as the frame before left it (TutorialSystem::Update calls
  it first): the next button (button_close) is shown unless HideTutorialNextButton is up (oracle: visible from 453,
  the port's flag goes at 452), the typed count (SetTextEntryEnd +0x98), the close-up of +0xa4 shown at local x =
  slide x 88 - 88. The button's pulse (popup_continue, frames 0..8 of button_continue_popup) runs only while the
  button is visible and on its "idle" label: a finger on it (ButtonMenuItem "active", frame 9) stops it (oracle
  455-456). The constructor plays popup_continue and moves the button to NormalizedScreenSizeX - 32 = 449.
- **The slide** (+0xa0) goes out only while IsActive is false (TutorialSystem::Update 0x305ea8), i.e. after the
  outro, not when the tutorial disables the menu; the port's tutorial lets it go 20 frames earlier. Nothing in the
  simulation reads it before the next intro, so the visualizer keeps its own copy (`_vslide`). Toolbar::ShowScore
  uses IsActive too: the score appears when the outro is over.
- **Toolbar** (ui): buttons on "disabled" / "active" (pressed) / "idle"; a locked kind's text fields hidden (drawn in
  colour 0); the BlinkToolbar arrow shown and started with GotoAndPlay(0) when it turns visible (887); the intro
  when HideToolbar goes (827, idle at 857). Text fields take the item's world colour (GetSpriteColor; 0 while the
  item or the menu is hidden), the wave bar its colour times the item's (it fades in with the intro).
- **ToolbarBanner** (ui_banner): Show = SetText + intro; Update starts the outro as soon as the intro is idle.
  **ToolbarSimpleBanner** (ui_banner2): Show(text, hold) = intro; its Update starts the outro once the hold time
  (0 for the countdown) is used up. ToolbarBanner::Draw: rect over label_banner_bg's box in (0, 0, 0, its alpha),
  the menu, the text.
- **Trail menu** (Visualizer::UpdateButton / UpdateInterfaces): a new sprite tree does not play; each button held
  on its state; the arrow shown while BlinkTrailMenu names the button, restarted (frame 0, looping) when it turns
  visible or does not play; the tree's clocks run from the frame the menu is made in (arrow made at 1404: frame 1
  at 1405).

Measured (`tools/port_draws.sh level0 <frames> -v`), whole draw lists, after the menu module:

| frame | what is on screen | result |
|---|---|---|
| 125 | tutorial panel intro | **EQUAL** |
| 300 | tutorial, hidden toolbar | **EQUAL** |
| 840 | toolbar intro | **EQUAL** |
| 900 | toolbar arrow, typing | **EQUAL** |
| 1500 | trail menu arrow | **EQUAL** |
| 3290 | tutorial outro | **EQUAL** |
| 5000, 8400, 9573, 10400 | close button pulse | **EQUAL** |
| 6900 | banner intro | **EQUAL** |
| 7030 | banner outro | 2 floater quads in swapped order (the floater map's walk order; not a menu) |
| 9880, 9905 | simple banner countdown | **EQUAL** |

Oracle dumps for the animation frames: `tools/oracle/draw_frames.py level0 125,840,900,3290,6900,7030,9880,9905`.

Not matching yet: ui_top still drawn as a static sprite (its constructor runs intro then idle in the same frame;
equal so far). Blend flag 4's meaning (the painters ignore it). (The won screen and the damage flash are ported:
below.)

### The won screen (ported: `game/draw/won_menu.gd`, 2026-12-18)

GameWonMenu (ctor 0x345c84, game.c 167468-168528; Update 0x343f64, Draw 0x344adc) is made at level frame 10477
on the sprite `menu_levelwon` (Sprites/ingame.bin), intro at once, idle at 10507. Its only layout is the ipad one:
`$129$` (menu_levelwon_ipad) spans the root's frames 0..19, so at the "iphone" label (9) the switch is the ipad
copy (GameMenu.make already picks it). Content (`menu_levelwon_content`, scene units / 2): panel_levelwon
(PanelMenuItem: the 9-slice `menubg_*` TextureFills drawn before the menu's quads, oracle rect 83,32 .. 390,276),
sunburst, two brown boxes, title star, label_title (map_title font), pen stroke, the bomber close-up (z 3),
button_continue and button_playagain (labels idle 0 / active 9 / disabled 20), label_message, label_score,
label_scoretext, label_{resources,kills,bonus}{,text}, label_stars0..3 and label_starpos0..3 (where the star
sprites stand). Draw order at 10520 (oracle ops 281-): PrimitiveBatch(identity) rect (-11, -11, 491, 332) colour
0xbf000000 (label_black's alpha), menu mark "Warmup", the nine fills, AbstractMenu::Draw quads, the labels, then
GameWonMenu's own Begin and the star quads. Ctor facts: +0xd0 = -1 (shown score), +0xd4 = 100 (count-up speed),
+0xcc = the target score (sum of the parts), SetText alignments 7 (values) and 3 (texts); +0xa0 / +0xa4 the two
buttons, disabled until the +0xc8 timer runs out. Oracle frames: `build/oracle/draws/level0_{10480,10520,10600,10670}.json`.

Result: level 0 frames 10476-10480, 10520, 10600 and 10670 equal the oracle's (all 22 dumped level 0 frames equal).
What it took, each checked against the oracle:

- **When it appears.** World::Update makes the menu when Simulator+0x100 is set (an update ran with all waves
  done; the port's `Simulator.won`), so at 10477 the dark rect already draws (alpha 0). StartAnimation gives the
  menu a zero update, then System's update another zero one in that frame; from 10478 it gets 1/60.
- **Time under a World menu.** World::Update updates the menu with the real time, then runs the camera, the
  UserInterface and the banners with 0 (the tutorial menu keeps the real time: menu probe at 10478). The
  Visualizer gets 0 once Simulator::AllWavesDone (aphid pool clocks stand still from 10477). ui_top's clip keeps
  following the level frame.
- **BOOT_FRAMES is 316, not 317**: the wave-bar pulse time fits (frame + 316) / 60 for every frame 10476-10670.
- **Panel box.** PanelMenuItem::Initialize (clone 0x344f3c) stores 36.0 at +0x5c for GameWonMenu: the nine
  fills cover the item's box grown by 18 on each side (101,50 .. 372,258 becomes 83,32 .. 390,276).
- **Score parts** are Simulator+0x104..+0x110, AddScore's sums by type: label_resources = type 0 (level 0: 170),
  label_kills = type 1 (76), label_bonus = type 3. Count-up: shown = min(target, int(shown + speed x dt)),
  speed = int(speed + dt x 80), from shown 0, speed 100 (246 reached at 10599).
- **Star** place: the item's polygon centre (250, 132 for label_starpos0); colour = the item's world colour; a
  star without its item stands at 10000, 10000.
- **Continue** (UiButtons hit on the button's box): first press finalizes the score, second press starts the
  System transition; **Play Again** restarts. System::UpdateTransition: t += dt, alpha = t x 4.2105265 up to
  0.25 s, then the screen switches; System::Draw adds a black PrimitiveBatch rect (-1, -1, 481, 322) with that
  alpha. While it fades out the World is not updated (oracle 10670: the tutorial button pulse and ui_top stand
  where they were at 10667, the release); a transition started in a frame's input gets its first step next frame.
- compare_draws.py maps the GameWonMenu Begin caller name.

### Floater draw order (2026-12-18)

DrawFloaters walks the floater map (Visualizer+0xd0, HashOrder) calling FontLayout::Draw for each, but the oracle
logs all the FontLayout::Draw calls before any glyph quad reaches QuadBatch::AddEntry (frame 7030: three fonts,
then three quads in the same order). The port collects the glyphs and adds them after the walk; 7030 now equal.

### Projectiles, shadows and flight heights (drawn, 2026-12-20: `Visualizer._update_objects`, `_draw_group`, `_draw_shadows`)

Read from the machine code (evidence C), then checked against the oracle's draw lists (B):

- **EntityAdded case 2** (0x2d0528): a projectile gets a VisualProjectile only when its definition names a sprite
  (ProjectileDefinition+8): the bombs (`ant_spitter_projectile`), `bomberwasp_projectile`, the spitters' shots,
  `mortar_bug_projectile`, `aa_fly`. Death explosions and the burners have none: the burner's fire is only its
  `bombsplat` hit effects (one every 0.4 s), already drawn as effects. The sprite's root plays (looping, restarted if
  done), then UpdateProjectiles runs once with a zero time. The draw group is the definition's +0x0c (copied to
  Projectile+0x24): 1 for most, 2 for `aa_bug_projectile`, 3 for the mortar shell.
- **UpdateProjectiles** (0x2ce9a8): the sprite at the projectile's position (+0x14) and angle (+0x1c), no scale;
  `Sprite::SetDepth(+0x20)` (every node's depth = the height: the quads' model z); held on the animation label
  (+0x90, "idle": the constructor's TriggerAnimation, nothing else sets it) with that frame's first visible child
  playing, looping. While +0x20 != 0 a `blobshadow` sprite stands at the projectile's position.
- **Height** (+0x20): only the mortar shell (kind 0) has one, set by Simulator::UpdateProjectile (0x394568) before it
  moves: t = total - d (total = Projectile+0x48, the start's distance to the aim point; d the distance now),
  h = 0.5 x float32((float32(t x total) - t^2) x 0.001 in double): a parabola, total^2 / 8000 at the top. The
  simulation does not keep it (it changes nothing there), so the Visualizer computes it from the shell's position
  before each update (`_mortar_height`).
- **Game objects** (UpdateGameObjects 0x2cc0c4) do the same with their Entity+0x20: SetDepth (the ant bomber's 1..13,
  the bomber bug's 15, 0 for walkers) and a `blobshadow` while it is not 0. The port had put every air quad at z = 1;
  now a creep's quads stand at its height (oracle level 1 frame 285: the bomber at z 13), an effect's at its bitmap's
  depth (1) as before.
- **Draw order**: Visualizer::Draw(group) draws the projectiles last, after the effects, in the walk order of the
  projectile map (Visualizer+0x54, `HashOrder`). DrawShadows (its own Begin with the world view, after the parallax
  layers) walks the game object map, then the projectile map. Groups 2 and 3 are both drawn through the parallax
  effect with the identity view (World::Draw): the mortar shells rise towards the camera with their arc.

Checks (`tools/port_draws.sh <name> <frames>`, whole draw lists; oracle `tools/oracle/draw_frames.py`, which now takes
`--play REC` (a play.py recording's touches), `--script NAME` (its `before`) and `--heal` (the immortal hive); the
port's `draw_frames.gd` takes the same through `ANTHILL_UPGRADES` and `ANTHILL_IMMORTAL_HIVE=1` and writes under
`ANTHILL_PORT_DIR`):

- `level1` (airstrikes: the bomber's height and shadow, its bomb, `bombsplat`, `bombcursor`): frames 230, 260, 280,
  285, 290, 296, 300, 320, 780, 1800: **10 of 10 EQUAL** (before: 0 of 10; the bomb, the shadow and the bomber's z
  were missing or wrong).
- `level1.burn` (`--play level1.burn --script level1_burn --heal`, the burners): 290, 300, 320, 350, 400, 445, 480,
  1500: **8 of 8 EQUAL**.
- `level21.bomber_immortal` (`--play level21.bomber_immortal --heal`: the bomber bug at height 15 with its shadow,
  `bomberwasp_projectile` bombs, `explosion`): 5760, 5970, 5985, 6000, 6015, 8010, 8595, 8865: every projectile,
  shadow, flyer and effect quad equal; the frames then differed by 6 group-0 objects that are not projectiles: the bunkers, drawn since (8 of 8 EQUAL, "Bunkers" below).
- `level20.mortar` (new recording: `ANTHILL_PLAY_SECONDS=160 play.py level20 --script immortal_hive --out
  level20.mortar`; the first mortar bug comes in wave 3, its first shell at frame 6640, aimed at the hive): 6640,
  6645, 6700, 6750, 6800, 6865, 6870, 6880: the shell (group 3, z = its arc height, 40.839 at 6750 in both), its
  shadow and the `explosion` equal; the same 6 group-0 objects (the bunkers, drawn since) and one UserInterface item (below).
- Unchanged: `level0` 22 of 22 (to 10670) and 27 of 27 (10676-10900, `--no-world-quads`); `boot` 83 of 84 as before
  (frame 700 is a level frame the boot script does not reach).

Left, not projectiles (found on these frames; **since drawn: they are the `bunker` creeps**, "Bunkers" under the gameplay pieces): 6 group-0 objects of levels 20 and 21 (sheet rect
220,1020 100 x 100 in colour 0xfdfdfdfd with 12 small 9 x 9 quads each) that the port draws as one quad in colour 0 at
scale 0.74: most likely the milk larvae, which the simulation does not port yet. (The level 20 UserInterface item,
the skull marker at the screen's edge, is ported now: next section.)

Not compared with the oracle: the anti-air shots (`aa_fly`, group 2; the only recording with AA bugs,
`level8.strike`, leaves the oracle at frame 5220, before they come) and the player's spitters' shots (no recording
buys spitters). They go through the same code as the compared kinds.

### The boss pointer at the screen's edge (drawn, 2026-12-20: `Visualizer._update_pointers`, `_draw_pointers`)

The skull in a ring with an arrow at the screen's edge is a UserInterface **Pointer** (UserInterface+0x1c, a vector
of {id, sprite, position, time left}), read from the machine code (evidence C):

- **Who gets one.** Simulator::CreateCreep calls UserInterface::AddPointer(position, CreepDefinition+0x108, 30 s) when
  the definition names a `WarningPointer`: `boss_cursor` for **greenboss, supergreenboss, mortarbug, deerbug, aabug**
  (creeps.xml; no other creep has one). Simulator::UpdateSpawnSystem also adds a `warning_cursor` (the same
  arrow, its own icon `warning_icon_anim`) for each spawn of an Infinity-mode special event (SpawnSystem::GenerateWave pushes the event's place to
  SpawnSystem+0x18; UpdateSpawnSystem takes them last first) - `SpawnSystem.warnings`, the only change in game/sim.
  CreepSimulator::UpdateCreeps moves the pointer to the creep's place (UpdatePointer, before the creep's move) and
  DestroyEntity removes it. AddPointer: the sprite plays (PlayAll), is updated once with a zero time and stands at the
  place with its `arrow` child shown at the instance's rotation; the ids count from 1.
- **UserInterface::Update** (0x36dc68; World::Update runs it after Camera::Update, before Simulator::Update, so it
  sees the pointer as the last frame's update left it): rect = the camera's view rect (+0x68) moved in 20 on every
  side. Outside it, the sprite goes where the line from the rect's centre to the pointer leaves the rect
  (fpRect::CollidesEdge: top, left, bottom, right, the first edge crossed; fpLineSegment2::Collides gives the point),
  `arrow` shown (Sprite+0x5c) and turned (Sprite+0x28 replaces the instance's rotation) to GetAngle(the unit vector from
  that point to the pointer), and the time runs down by the frame's time. Inside: the sprite on the pointer, `arrow`
  hidden, the time runs down 15 times as fast. At 0 the pointer goes: **30 s off the screen, 2 s on it**, even while
  the creep lives (level 20: the mortar bug's marker is gone from frame 7615). The sprite clock runs on the frame's
  time (`warning_boss_icon_anim`: the ring's pulse).
- **UserInterface::Draw** (0x36c674): Begin(world view), each pointer's sprite in the vector's order, then the
  toolbar. Quads: `arrow` (`warning_cursor_gfx`, scale 0.5), then the icon; model z = the bitmap's depth (1).
- **Widescreen.** `Visualizer.edge_margin` (main.gd: Wide.margin, the same as the trail's edge scroll) widens the
  camera's rect by the margin / zoom on each side, so the marker stands at the window's edge, 20 units in, and counts
  as on the screen when the window shows the creep. Zero under the checks (the original's rect). HD comes through the
  Painter's Atlas.texture like every quad.

Checks (`tools/port_draws.sh level20.mortar <frames>` with `ANTHILL_IMMORTAL_HIVE=1`; new oracle frames from
`draw_frames.py level20 ... --play level20.mortar --script immortal_hive --heal`): the UserInterface::Draw quads of
5808-5810 (none), 5811 (the mortar bug made: the marker at its spawn point, arrow at the instance's rotation), 5812,
5813, 6000, 6300, 6640, 6645, 6700, 6750, 6800, 6865, 6870 (camera shake), 6880, 7590-7610 (on the top edge, turned
towards the bug) and 7615, 7620, 7700 (gone after 30 s): same quads, sheet rects, colours and matrices; every number
within 1e-4 except 6300 (0.008 units, the walking bug). The frames' other differences were the bunkers (above; since drawn: all 23 frames EQUAL).
`tools/check_all.sh` MATCH x3; `level0` 22 of 22 and 27 of 27 unchanged. Pictures: `build/shots/level20.mortar_<f>_side.png`
(5811, 6300, 6750, 6870, 7610, 7615) and the widescreen window `build/shots/wide/2560x1080_level20_{6000,6750}.png`
(`tools/wide/shots.gd ... 2560 1080 p`).

### The game from the boot (ported: `game/flow/`, 2026-12-18)

`GameFlow` runs `System::Update`/`Draw` from the first frame; `game/tests/draw_frames.gd boot` writes its draw lists,
`tools/oracle/draw_frames.py boot` (or `tools/oracle/boot_dumps.sh`) the original's, with three taps (Play at boot
frame 401, minimap0 at 521, level0 at 641; centres from the oracle's menu items) and a fresh user dir whose settings
hold `RatingCounter = -1` (the rate prompt, an online service, never comes; otherwise it appears on some runs only,
by the persisted counter). Compare with `tools/port_draws.sh boot <frames> --no-world-quads`.

Equal, every op: boot frames 2, 3, 17, 30, 248 (logos and fades), 262, 265 (Menus fade), 274-480 (loading menu,
menu world skeleton, main menu, its outro, the campaign menu's intro), 495, 500 (campaign menu and control menu).
The map (523-645) is equal except the paths (below) and, at 523/530, the New! badge's wobble.
Pictures: `build/shots/boot_{100,300,360,500,560}_side.png` (oracle left, port right), all five in
`build/shots/boot/boot_sides.png`.

Timeline (boot frame = System::Update count): step 2 the logos (Menus/logos.bin `logo_animation`: Image & Form,
then the Nordic Game Program logo; this build has no Thumbstar art) under the System fade-in, which runs to 16;
Logos::Update (and AbstractMenu::Update, World::Update) return while the transition flag is up. The clip ends in
step 247 -> transition; at 262 the switch to the Menus (StartLoadingMenu: `menu_loader2`, the randomizer picks the
character (Next(4) over worker, soldier, spitter, bomber) and a `menu_loading_title0_<n>` title, not the last one).
Menus' own fade: 0.2 s, black rect alpha 5t (after the swap) or 1-5t (while a next menu waits). The menu world
(LevelData/menu.xml) is made at 274 (its InitializationQueue: the progress bar's clip is half the bar at 274, all
from 275); camera (0,0) on its first frame, (-17,-32) after, (1,0) once the main menu is activated (317). The
loading menu goes idle at 295 and starts its outro at once; the outro's end -> StartMainMenu (method 1: swap when the
outro is done). Play -> StartCampaignMenu (method 1) at 403; MenuOutroComplete 472, swap 473. minimap0 ->
CampaignMenu::OpenTerritory -> MapMenu (submenu). level0 -> Menus::StartGame -> System transition; the level is
made at about 658.

The menu world's creeps and ants are not drawn (bombers, spitterbugs, firebeetles are not ported); on the compared
frames they stand off screen right (x 500-580), so `--no-world-quads` leaves out the quads of the World batches.
Static art, backdrop and every Begin are compared.

MapMenu::Draw (one batch after the menu): per level the stars (UpdateStars: `level_star` "active"/"inactive", one per
star tier + 1, in the `label_stars_level<K>` rect: x = left + 7.5 + i x 15 (east labels: flush right; closer when
they do not fit), y = middle; the item's world colour), then the icons (UpdateIcons: unlocked / locked / boss-locked
states at the `label_button_level<K>` rect, item colour). The icons are `button_level_states` held on its state label
("disabled" / "unlocked" / "cleared", "_boss" added for a territory's last level unless cleared) and drawn at the
`label_button_level<K>` rect's position: the 6 points the icon stands right of that rect are the label child's own
instance offset (the cleared child sits at 10, -24), so no measured offset is needed.

PathMenuItem (`path_<level>_<n>`, drawn in the label order after `label_maptitle`): once the item has a state, a
Spline2D through its "path" polygon marker (the item's world transform applied) and TexturePath::Draw: one
`path_dot_map` every 5 points (n = int(length / 5)), centred (texture size / content scale = 2.5, offset -1.25),
source 2.5 x 2.5, in colour 0xaa00429e (a cleared level: 0xff0064ed), each channel x the item's alpha byte / 255 in
float32. The New! badges (`label_map<i>_new`) are set to frame 0 by the CampaignMenu constructor
(SpriteGotoAndPlay(0)), so their wobble (label_new_anim frames 35 to 63) is in step with the oracle's.
Boot frames 2 to 656 (84 dumped) are equal op for op, the map with its paths included.

The level's World menus (`game/flow/level_menus.gd`) run in the World's menu slot (Visualizer.world_menu) as the
won screen does: the menu gets the frame's time, everything else none; it is drawn last and takes the input alone.
PauseMenu: World::DoPause when ui_top's `button_pause` fires (on the finger's release); the simulation stands
still while it is open; Continue removes it at once (no outro); Restart and Exit fade out. GameOverMenu: made by
World::Update once the hive is destroyed (level 11, no input: dies in frame 4537's update, drawn from 4538 in alpha
0 until the intro shows it at 4550); its hint is `menu_gameover_hint_<level>` or a universal hint picked by the
shared randomizer. Both draw a PrimitiveBatch rect (-11, -11, 491, 332) in black at `label_black`'s alpha, then
the menu (panel nine fills, quads, labels in the item order). Compared: `level11_pause` (tap the pause button at
300, Continue at 400; frames 299 to 440) 12 of 12 equal, `level11_lost` (frames 4530 to 4700) 14 of 14 equal.
Found on the way: a toolbar kind whose `Start<Kind>s` count is below 0 starts disabled (Simulator::Simulator);
the hidden TutorialMenu still begins its batch; the hive's removal (Simulator::DestroyEntity ->
TrailSimulator::OnHiveRemoved) cancels the build trail waiting at it; the wave bar's pulse uses the game time
summed in float32 and sinf (level 0 frame 10600, level 11 frames 4530 and 4550).

The return from a level (oracle, level 0 won, Continue): the System switches to the menus in the frame its fade-out
ends (10682; the fade-in keeps alpha 1 that frame) and Menus::StartLoadingMenu shows the boot's LoadingMenu
(menu_loader2) over the menu world, which loads again (its Level 12 updates later, as at boot), drawing from the
shared randomizer the level left (913075271, 754686717 at 10680, the port's sim.rng exactly). The loading title is
`menu_loading_title<character>_<n>`, its tier the close-up's character (worker 0, soldier 1, spitter 2, bomber 3)
and "not the last one shown" compares the key (boot: title0_3, the return: title2_3). Level frames 10681 to 10735
are equal op for op (`--no-world-quads`: the menu world's creeps are not ported). After the loading menu
(StartPostLoadingMenu at 10734) the original opens the upgrades menu (Menus::StartUpgradeMenu, method 1, drawn from
10738); so does the port (below), equal op for op at 10738 and 10740. After a lost level or Close the campaign menu
opens with the level's territory (the CurrentTerritory setting).
The oracle run used to crash a few frames after 10740 in DialogCallback::dialog_show: the upgrades menu's
OnIntroEnded shows its first-visit help as a native alert (MessageBoxHandler::ShowAlert, menu_upgrades_help_*), and
the oracle has no platform dialog layer. `tools/oracle/godot.py` now stands in for ShowAlert (an alert has only OK
and no callback: noted, the game goes on as after OK; draw_frames.py logs it as an "alert" row).

### The upgrades menu (ported: `game/flow/upgrade_screen.gd`, `game/sim/upgrades.gd`, 2026-12-18)

UpgradeMenu (menu_upgrades; ctor 0x286d68, UpdateTextFields 0x284eb8, ShowScreen 0x285fb0, Update 0x2867cc). Two
screens in one menu: 0, the four ant columns (name, three skills each with title, cost, star icon and + button, a lock
over a unit no won level introduced yet); 1, one upgrade's info box (title, cost, description, Close, Upgrade).
ShowScreen enables one screen's items and disables the other's (a disabled item neither draws nor takes input), then
UpdateTextFields: "Available:" = SessionSystem::GetFreeStarsCount (the stars of every level with a score + the bonus
stars of the star packs - the costs of the upgrades bought); per unit, IsUnitIntroduced (a level with a score > 0
lists the unit in its IntroducedUnitTypes: level 0 worker and soldier, level 1 bomber) hides its lock and shows its
skill items; a bought upgrade's button shows its gold star (sub-sprite "state" on "upgraded"); a button is disabled
(its lock picture) unless the unit is introduced and the upgrade available (its RequiredUpgrade bought). Upgrade
(OnUpgradePressed): BuyUpgrade if CanBuyUpgrade (not owned, available, cost <= free stars), save, back to screen 0.
Back: Menus::StartCampaignMenu; Buy stars: the shop (Menus::SelectProduct), in the port the cheats. Update: the ant
close-ups grow to 1.15 (the info box's unit) or shrink to 0.85 and grey (rgb t x 0.4 + 1 - t, t = (s - 0.85) x
-6.67 + 1) at 0.7 per second, back to 1 on screen 0 (SpriteSetScale / SpriteSetColor: `SpriteClock.scale`, `.tint`).
Texts and alignments are the oracle log's SetText rows (boot 11051).

Found while matching level 0 frames 10738 to 10900 (first try 0 of 2, then equal):
- the menu world's camera moves to (1, 0) when the upgrades menu activates, as it does for the main menu;
- SwitchMenuItem::FindMenuItems starts every sprite named `animation...` (no menu item) playing, looping: the
  "Available:" star (`animation_star`, 80 frames) turns from the menu's creation; other sprites stay still (the
  close-ups' 40-frame clips stand on frame 0);
- a label hidden by SpriteSetVisible (a locked unit's skill titles and costs) is still laid out by
  LabelMenuItem::Draw, in colour 0, in the box its sprite had when last updated: each switch clip (intro, idle,
  outro) has its own copy of the content, so during the intro the box of the intro's first frame (the zero-time
  update of StartAnimation, to 10752), then the idle clip's (from 10760), not the current one (`MenuScreen.ghosts`).
Not drawn by the port: the two native message boxes (the first-visit help; "skip upgrades?" when leaving with stars
unspent and none bought), platform dialogs outside the game's drawing.

**What an upgrade does** (CreepDefinitionTable::UpdateOverrides 0x2a89b0 and ProjectileDefinitionTable::
UpdateOverrides, run by World::InitializeStep1 when a level is made; `Upgrades.apply` on the level's GameData):
worker Speed MoveSpeed x 1.3, Backbone Strength x 2 (Simulator::GetWorkerStrength: fewer ants carry a heavy piece),
Courage (CreepSimulator::FindEnemyToFleeFrom flees only from Scary creeps); soldier Brutality AttackDamage x 1.5,
Toughness Health x 1.5, Grenades a death explosion (death_bomb_small, 150 damage, radius 40); bomber Evasion
EvasionChance 0.25, Carpet (CreepSimulator::FlyBomb), Burn (burner bombs); spitter Rapid Fire AttackDelayTime x 0.5,
Goo SlowEffect 0.17, Splash DamageSplashRadius 32. In the simulation: the worker's three and the soldier's damage and
health; the grenade, bomber and spitter values are written into the definitions but their units, projectiles and
death explosions are not ported yet. With nothing bought the definitions are untouched (tools/check_all.sh MATCH x3).
Saved in `user://progress.json` ("upgrades", in the order bought).

Oracle caveat: in one long boot run the original's QuadBatches draw only their first entries after about boot frame
500 (frame 560: 28 quads instead of 432); in short runs they do not. `tools/oracle/boot_dumps.sh` dumps 4 frames
per run and ends with a run to 700 so `boot_log.jsonl` holds every tap. Cause not found (suspected: the stand-in
VisualServer's memory).

**The red damage flash** (ported: `Visualizer._damage_flash`). Simulator::HitTarget on the hive calls
Toolbar::ShowHiveWarning (0x381bf4) with the damage as a share d of the hive's maximum health: Toolbar+0x100 becomes
0.7 x min(10 x max(d, 0.025), 1) when that is more (a "hive hit" cue plays when it was 0); Toolbar::Update counts it
down by the frame's time, before the simulation's update (the frame of the hit draws it whole). At the end of
Toolbar::Draw (0x384f04), while it is above 0: four ShadedQuads (identity matrix), one per screen edge, from the
edge in (255, 0, 0, 255) x a to an inner edge in colour 0, a = Interpolate(t / 0.7, 2) x 0.6 (2k - k^2), bytes
truncated, the inset clamp((t + 0.5) / 0.7, 0, 1) x 0.1875 x the screen width, over the normalised screen area
(-1, -1) to (479.99997, 321). Constants read from the library (Ghidra's DAT_ addresses are the image's + 0x10000):
0.025, 0, 0.7 and 1.4285715, 0, 0.6. The oracle records ShadedQuad::Draw ("shaded": blend, 4 points, 4 colours,
matrix; triangles v0 v2 v1 and v1 v2 v3). Level 11 with no input, the first hit (2.5 of 1500) at frame 2453:
`level11_flash` 2452 to 2475 equal op for op (10 of 10); level 0's hive hits (6900, 7030, 8400, 9880) and level 11's
end (`level11_lost`) re-dumped with the hook. Found on the way: the wave bar's colour follows the previous frame's
share (Toolbar::Update before the simulation: a new wave's empty bar still pulses, level 11 frame 2454).

## HD art (Stage 2, started 2026-12-18: `tools/hd/`, `Atlas.hd`)

A separate layer over the faithful port: the draw lists do not change, only the pixels the Painter samples.

**Pictures.** The game draws from: the sheets `Sprites/ingame_0[4444]` (337 frames), `Sprites/ingame_0[8888]` (15),
`Levels/levels_0[4444]` (42; level art and the menu world), the 8 Latin BMFont pages `Fonts/*.webp` (one page each,
158 to 188 glyphs), 70 loose menu bitmaps `Menus/{loader,logos,menus}_$sym_N*.webp` (one symbol each), the tiled
`Backdrops/dirt0[1-4]` (TextureFill), the nine panel pieces `Textures/menubg*` (tiled by the won screen, cheats and
scores dialogs) and the trail dots `Textures/path_dot*`. All go through one function, `Atlas.texture(path)`
(`game/draw/atlas.gd`); the Painter is the only caller that draws (`SceneFile` asks it for a loose picture's size).
The CJK font pages (batang, moebius) are not made yet (language choice is Stage 3).

**Making them.** `python tools/hd/upscale.py [names]` -> `assets_hd/<same path>.png` (git-ignored, like
`assets_original/`), about 8 minutes on the RTX 3070 for all 98 (later runs reuse the cached model answers in `build/hd_cache`), then `python tools/hd/check.py` (ALL CHECKS PASS:
size, frames in place, outlines within 1 px, nothing outside the frames, clean transparent edges, close to the
original once shrunk, fine detail). Real-ESRGAN ncnn-vulkan and its two x4 models (`realesrgan-x4plus-anime` for
lines, `realesrgan-x4plus` for texture) are the ones 9 Heroes uses, in that project's `build/tools/esrgan`; the path
is the `ESRGAN` variable. Steps, per picture:
- sheets are cut per frame (`.txt`), font pages per glyph (every `.fnt` naming the page), so a neighbour never bleeds
  into a frame; art no frame lists is kept too;
- colour and transparency go through the models separately; colours are spread under transparent pixels first;
- tiled pictures are padded with their own opposite edge along the axes they repeat in (backdrops, the panel's middle,
  the 8 x 8 fills: both; panel top / bottom: across; left / right: down; corners: none), so tiles meet without a seam;
- the result is held to the original (shrunk, compared, the difference added back), crispened without halos;
- out scale 4, or 2 for the two big sheets (`OUT`: 4x would be 53 million pixels each), area-shrunk with
  premultiplied colour;
- every fully transparent pixel finally takes the nearest visible colour (alpha stays 0), so linear filtering and
  mipmaps never pull black into an edge.

**Loading.** With `Atlas.hd` on, `Atlas.texture` loads the HD file, makes mipmaps and calls
`ImageTexture.set_size_override(original size)`: the texture reports the original's size, Godot normalises source
rects by it, so every rect (content units x 2), tile size and picture size is the same number as before and samples
the same place, N times finer. A missing HD file, or one whose size is not a whole multiple, falls back to the
original. The Painter draws HD art with `TEXTURE_FILTER_LINEAR_WITH_MIPMAPS` (the originals as before). Measured:
the two big sheets load in about 0.4 s each (PNG decode and mipmaps), a font page or menu bitmap in 30 to 45 ms; all
98 pictures with mipmaps take about 0.36 GiB.

**On and off.** On for play; off under `-s` scripts (every draw-list, replay and chain test), so the checks are
untouched (and they compare draw lists, which hold paths and rects, not pixels). `ANTHILL_HD=0` or `=1` decides over
both (e.g. `ANTHILL_HD=0 godot --path game` plays the original art); F2 switches while playing.
The window now uses `canvas_items` stretch with kept aspect (`project.godot`): a larger window draws the same picture
at its own resolution (black bars if its shape differs), which is what lets the HD art show; 960 x 640 is unchanged.

**Pictures to look at.** `godot --audio-driver Dummy --screen 1 --path game -s ../tools/hd/sides.gd -- OUT 3
name=list.json ...` paints a port draw list (`build/port/draws/`) with the original art (left) and the HD art (right)
at 2880 x 1920 each: `build/shots/hd/{logo,title,territory,map,level0_1500,level0_5000}_hd_side.png` (boot frames 100,
360, 500, 560). The game window itself at 1920 x 1280, level 0 frame 1500, original then HD:
`build/shots/hd/window/level0_1500_window_side.png`.

**Found and fixed while looking.**
- Font pages through 9 Heroes' lettering mode (fill and outline only) turned the soft drop shadow into grey blotches
  (difference 24.9): the fonts here are white letters with a bevel and a soft shadow, so they take the picture mode
  (difference 4 to 7, crisp letters, shadow kept).
- The backdrops came out inked: the line model and the detail boost drew dark contours round every leaf of the
  blurry ground. Backdrops (`SOFT`) take the texture model only, no boost, a third of the sharpening (difference
  1.72 -> 0.18).
- The panel corners and sides were first padded by wrapping both ways, which pulled their opaque side across the
  transparent edge (outlines moved 6 to 12 px, 2.8 % fringe pixels); now each piece wraps only along the axis it
  repeats in.

**Review (2026-12-19).** `python tools/hd/review.py [--sheets] [--zoom N] [--before DIR] [names]` measures every
frame, glyph and loose picture against its original and ranks them (`build/hd_review/report.md`, `.json`); `--sheets`
draws original | HD contact sheets of every unit (`build/hd_review/sheets/`), `--before DIR` original | before | after
crops of what changed (`build/hd_review/fixes/`, `worst20_before_after.png`). Its findings are fixed by rules in
`tools/hd/overrides/settings.json` (what, why and the crops: `tools/hd/overrides/LOG.md`): a clamp against the black
lines the line model drew between light art and its soft shadow (all transparent art), a colour match per frame,
dither smoothing before the models (backdrops, level sheet, panel middle, dirt sprites, flat yellow icons), the
texture model alone for textured level frames, and a clean resample for the panel's border pieces and one silver
star. `HD_OVERRIDES=file` tries another rules file. Flagged units 1043 -> 333 (the rest looked at and
left, listed in the log); all checks pass. New side pictures: `build/shots/hd/{title,map,level0_1500,level0_5000}_hd_side.png`.

**Still to judge.** The panel's bottom side shows a step every tile in both modes (the original tile is not
seamless). The dither checker in the backdrops is about halved, not gone (more smoothing turns the ground to paint).
Not packed for the GPU (BC7, as 9 Heroes does) yet: plain PNG keeps the tools simple at 0.36 GiB.

## Widescreen (Stage 3 comfort option, 2026-12-18: `game/draw/wide.gd`, `Wide`)

A window of any shape is filled instead of getting black bars: 16:9, 16:10, 21:9 and taller ones (4:3). Like the HD
art it is a layer in the Painter only: the Visualizer and GameFlow make exactly the draw lists of the 480 x 320
original, the simulation and its camera (whose shake draws from the shared randomizer and through which every touch
is mapped) are not touched.

**How.** With widescreen on the window's stretch aspect is `expand` (`Wide.apply`, at start and on F3): the logical
viewport keeps 640 (or 960) and grows the other way with the window's shape (2560 x 1080: 1517 x 640; 1440 x 1080:
960 x 720). The Painter draws the unchanged list into it:
- the original's 960 x 640 picture is centred (`Wide.offset`, whole logical pixels);
- the world simply reaches further: the camera's view, the parallax projection (about the screen's centre,
  `Painter.layer_view`) and the air group's perspective are linear in screen units, and nothing in a level is culled
  (every static entry and game object is in the list), so what lies left and right (or above and below) of the original
  screen is drawn by the same ops; the backdrop's TextureFill and any rect or fill that covers the original screen (the
  fades, the menus' and won screen's dark rects, the loading menu's black, the tutorial's and banners' bands) are
  widened to the window along the axis they span (`Painter._widen`);
- the level's HUD menus (batches `AbstractMenu::Draw (Toolbar / TutorialMenu / ui_top)` and their `LabelMenuItem`
  batches) are pinned: each quad or glyph moves by the margin towards its side, chosen from its centre on the original
  screen (`Wide.hud_side`): the toolbar's wave bar (x 0-128) left, its food count (197-245) in place, the buy buttons
  with their counts and prices (267-467) right, all down; the tutorial's close-up and magnifier left, its next button
  right, its message centred, all up with the band; ui_top's pause right and up. Banners, floaters and the trail menu
  stay with the world or the centre. The damage flash's ShadedQuads are stretched to the window.
- menus (logos, loading, title, territories, map, upgrades, pause, game over, won) stay centred at their original size;
  the menu world behind them (LevelData/menu.xml's jungle) fills the sides.

**What lies beyond the level's edges.** Camera::SetTranslation keeps the original screen's rect inside the level rect
(PathFinder::Init's: level 0 is 0, 0, 1179 x 963) with margins 0.1 (0.2 at the top), at zoom 0.5 to 1; it is not
changed, so at an edge the wider window shows up to `margin / zoom` world units past the rect (21:9 at zoom 0.5: 278).
There the level's own art goes on: the backdrop (the level's BackdropTexture, tiled without end), the ground layer
(level 0: x -82 to 1148) and the parallax foliage, which the level art already places well outside the rect (level 0:
-161 to 1355 across, -160 to 1161 down) because the original's parallax shows it moving in from the edges. Nothing is
stretched and no black is added.

**Touches.** `Wide.to_screen` maps a window point back to screen units ((p - offset) / 2; with widescreen off the old
p x 480 / viewport), so a finger on the world reaches the world point drawn under it. A finger that comes down on a
pinned HUD button where it is drawn (its hit polygon, data/ui.json via UiLayout, or ui_top's pause box as LevelMenus
tests it, moved by its shift) is moved back by that shift until it is lifted (`Wide.remap_touch`, in `main.gd` when a
frame's touches go to the World): it reaches the button where the original has it. One on the widened part of the
tutorial's message band (while the panel takes touches) is taken as one on the band's nearest original edge. Only
buttons that are shown count (not the toolbar's under HideToolbar, the next button only while the step shows it, none
while a World menu takes the input).

**Checks.** With widescreen off (always under `-s` test scripts unless `ANTHILL_WIDE` says otherwise) every transform is
the identity and the draw lists are as before: `tools/check_all.sh` MATCH x3, `tools/port_draws.sh level0` 22 of 22,
the boot frames and `tests/chain.gd` unchanged. With it on, `tools/check_wide.sh` replays level 0 from the recorded
touches at 2560 x 1080, 1920 x 1080, 1920 x 1200 and 1440 x 1080 (`ANTHILL_WIDE=1 ANTHILL_WIDE_WINDOW=WxH
tools/play_compare.sh level0 100000 touches --cam`): each touch is put where a player of that window would put the
finger (`Wide.touch_to_window`: a pinned button where it is drawn) and taken back through the window's own mapping
(`Wide.window_touch`, in doubles so it comes back exactly); all four: 0 touches differ, MATCH on all 10,680 frames. The
recording holds 2 touches outside the phone's screen (y -6.6, the oracle script's), which no finger can make; they are
fed as they are.

**On and off.** On for play, off under `-s` scripts; `ANTHILL_WIDE=0` or `=1` decides over both; F3 switches while
playing (as F2 does for HD). The window can be resized freely (Godot's default); the picture follows at once.

**Pictures** (`tools/wide/shots.gd`: the real game window, main.gd as played, HD on; boot menus with the oracle's taps,
level 0 from its first frame with the recorded touches, the pause button tapped where it is drawn):
`build/shots/wide/<W>x<H>_{title,territory,map,level0_1500,level0_5000,pause,won}.png` at 1920 x 1080, 2560 x 1080,
960 x 640, 1920 x 1200 and 1440 x 1080, and `{1920x1080,2560x1080}_edge.png` (the camera dragged against the level's
top edge). The 960 x 640 pictures are pixel for pixel the same with widescreen on and off (`build/shots/wide/off/`).
Make them with `ANTHILL_HD=1 ANTHILL_WIDE=1 godot --audio-driver Dummy --resolution WxH --position 0,0 --path game -s
../tools/wide/shots.gd -- boot ../build/shots/wide W H a|b|e` (`--resolution`: a window larger than the screen keeps
its size only when asked for at start).

**Still to judge.**
- The trail drawing's edge scroll (TrailSimulator::_edge_scroll, part of the simulation) starts when the trail's end
  is more than 165.6 screen units from the centre across (110.4 up or down), as on the phone; in a 21:9 window that is
  213 units from its sides instead of 74, so drawing towards a side scrolls well before the finger nears the window's
  edge. Changing it would change the simulation.
- At the camera's edges and on the title menu's far sides the level's backdrop (dirt and dead leaves) continues alone,
  past the last foliage of the level art; it reads as more ground, not as a border. No vignette was added.
- A world point that a pinned HUD item now covers (the window's corners) can only be reached by panning, as under the
  original's HUD; the recording's 2 touches outside the phone's screen are the only ones that land there.
- Menus are centred, not re-laid out: on 21:9 the title's Scoreloop / Facebook items and the map's Back / Upgrades
  buttons stay where the 3:2 screen has them, not in the window's corners.

## The Options menu and PC play (2026-12-19: `game/pc/`, `Pc`)

**The original's Options menu** (`imf::OptionsMenu`, `menu_options` in `Menus/menus.bin`; ctor 0x3531a8,
`Menus::StartOptionsMenu` method 1) is ported in `game/pc/options_screen.gd` and opened by the main menu's Options button
(it did nothing before). Its labels in the menu's item order (Back, Music Volume, Sound Volume, Reset progress, "Build
v1.0.4", Options), the panel with its nine fills, the two SliderMenuItems (the soldier chip for music, the red chip for
sound: the knob at the slider's two-point "range" polygon, 0..178 units, at the value; a finger down on the knob's bounds
presses it, a held finger moves it to its projection on the range, the release stores the value), Back (the volumes
saved, then the main menu). A new install's values are 0.5 and 0.8 (the oracle's knobs). Evidence B:
`tools/oracle/draw_frames.py boot --name boot_options --taps 400:button_options,500:button_mainmenu` dumps the boot with
those taps; `tools/port_draws.sh boot_options 403,420,480,500,502,504,510,520,540,600,640 --no-world-quads`: 11 of 11
whole draw lists equal (the main menu's outro, the options intro and idle, Back's outro to the main menu).
Reset progress is a native Yes / No box in the original (`MessageBoxHandler::ShowYesNo`, texts
`menu_options_reset_*`), drawn here in the game's dialog art (`menu_rate`, as the cheats) over the options menu; Yes runs
`SaveData.reset_progress()` (Menus::ResetProgress: levels, scores, upgrades; the cheats, like the store's star packs,
and the PC settings stay). The oracle has no stand-in for the native box, so it is not compared.

**PC play** (`Pc.on`: on for play, off under `-s` scripts, `ANTHILL_PC=0/1`) adds, all outside the simulation:
- *Settings* in `user://settings.json` (`Pc`): music and sound volume (the original's sliders; Music / Sound audio buses),
  window mode (windowed, borderless = `MODE_FULLSCREEN`, fullscreen = `MODE_EXCLUSIVE_FULLSCREEN`), window size (the sizes
  that fit the screen), VSync, frame-rate cap (30, 60, 120, 144, 240, unlimited), monitor (with more than one screen), HD
  art, widescreen, edge scrolling (off), key hints (on), the key bindings, whether the controls guide was seen.
- *The options menu's own pages*: tabs Game (the original page), Picture and Keys in its title row, in its lettering
  (map_medium, map_small) and its slider art (the track and the soldier chip, smaller) as switches; on the PC pages the
  original's sliders, Reset and version are hidden. Keys: edge scrolling, key hints, Controls guide (Show), All keys
  (Defaults), then every action with two key slots and its mouse alternative; a click on a slot waits for the next key
  (Esc cancels), a key taken by another action of an overlapping group is swapped, right click clears. Saved at once.
  The original's page is unchanged (the draw lists above are taken with `Pc.on` false).
- *The main menu's Exit* (the store builds' hidden "Return to Games Menu") is shown and quits; it and closing the
  window go through `Sound.end` (the sound stopped and its playbacks freed first).
- *The wheel over a volume slider* moves it a twentieth per notch (up louder), as its knob's drag does (2026-12-20).
- *The controls guide* (`ControlsGuide`, the `menu_rate` dialog with General Hardass's close-up): shown once before the
  first Play, again from Options > Keys; it names the current keys as a two-column list (what, then how), the general
  right of it, Change keys and Got it as round buttons in the panel's bottom corners (the dialog's own Back is hidden:
  Got it is the way back, and Esc presses it, `MenuScreen.back_item`).
- *Round buttons* (`RoundButton`) wherever a PC page or the port's own dialogs had a plain-text choice: put together
  from the original's pieces, no new art. The menus' glass buttons with painted icons in the menus' round-button layout
  (`button_mainmenu`: `menubutton_shadow_gfx` under, `button_active_gfx` ring over while active): Change keys with the
  main menu's Options icon (`menubutton_options_gfx`), the Reset box's No with the main menu's Exit cross
  (`menubutton_exit_gfx`). The in-game empty glass (`Sprites/ingame.bin` `button_gfx`) with an in-game yellow glyph, as
  `trailbutton_cancel` puts `icon_cancel_gfx` in it: Got it and Yes with `button_yes`'s tick (`button_check_gfx`), the
  best scores' Next with the won menu's Continue glyph and Previous with it mirrored, the Keys page's Show with the
  Continue glyph and Defaults with Play Again's. Labels: the menus' button lettering (`white_menu_medium`, as Back),
  the Keys rows' in their own `map_medium`. Looks: under the pointer the white ring at 0.7 and the bubble 4 % larger
  (`Pc.pointer`, set by the mouse's motion), the keyboard's highlight the ring at full strength (in place of the gold
  label), pressed the ring and the bubble 8 % larger, disabled dimmed. The bubble and its label are one input box
  (`MenuScreen.button_box`, which `own_input` and `MenuNav` use), so a click on the label presses it too.
- *The Reset progress box*: the message centred under the Reset button's own skull (`button_resetprogress_gfx`), No and
  Yes in the bottom corners; Esc and Enter with nothing chosen are No, the arrows choose.
- *Best scores*: seven rows to a page (the page buttons stand in the panel's bottom corners).
- *Input* (`main.gd`, `PcGame`, `MenuNav`), every action ending in what a finger or the original's own button does:
  camera keys (W A S D, arrows), right or middle drag, Shift+wheel and the horizontal wheel, the touchpad's pan and
  pinch, + / - and the wheel about the pointer, optional edge scrolling: `Camera.apply_translation_delta` and the
  pinch's zoom calls, counted in `World.scroll_total` / `zoom_total` (so the tutorial's "scrolled" / "zoomed" steps
  complete), only when a finger could move the camera (no World menu, camera mode 2, not FreezeAllInput / FreezeScroll /
  FreezeZoom), applied before the frame's touches and World::Input. 1-4: the toolbar's Toolbar::OnBuyAnt (TryBuyAnt)
  under the same conditions as the button (not under HideToolbar, not for a kind not enabled), held keys repeat after
  24 updates every 8; with the trail pop-up open 1-3 run its TrailMenuResult (not for a disabled kind) and Esc / right
  click its cancel. Delete runs the selected trail's delete button (CancelCreepTrail); Esc / right click deselect a
  selected trail (what a tap does), else Esc and P pause (World::DoPause, as the pause button), and the window losing
  focus pauses. Enter presses the tutorial's Next (while it is shown and enabled); Space does in the menus only: in a
  level a key bound to a level action takes it alone, and Space is the draw-trail key (below).
  A *left click on a trail selects it*: a click shorter than the 0.2 s hold that lands within 24 units of a creep trail,
  not on a button or the trail being drawn, keeps the finger down until the InputHandler's hold has selected the trail
  (TrailSimulator's hold part), then lifts it; only the touches change, so a replay of them gives the same game.
  *The press the hill's handle waits for* (2026-12-21, `PcGame.left_down` / `_feed_handle_press`): the owner, on level 0
  in Exclusive fullscreen, drew the soldier trail, then at "clean up" ("Victory! Now quickly draw worker trails to
  collect the corpses!") could draw nothing for the rest of the level. Cause: a trail was selected (its delete X up).
  A finger held still 0.2 s on a trail selects it, and every trail starts at the hill, so a press at or near the
  handle while no build trail waits there (the moment after a pop-up pick, a cancelled trail retracting for 0.2-0.9 s)
  or a slow start of a drag selects one. TrailSimulator::Input then cancels the build trail and PostUpdate starts none
  while a trail is selected: no drag draws until the selection is cleared. The original clears it with a tap
  (TrailSimulator::Input's first branch); on the PC a click near the hill was turned by the click-to-select above into
  a hold on the trails that start there, which selected the trail again, every time. Oracle evidence:
  `tools/oracle/scripts/trail_hold.py` (`level0.trail_hold`): a trail cancelled on its pop-up at 5229, at once a press
  held on the handle: SelectTrail at the hill's point (578.6, 522.3) from 5242, CancelBuildTrail, no ResumeDraw while
  selected; the port's replay of those touches is equal (`play_compare.sh level0 100000 touches` on that recording).
  The PC now: a click within the handle's reach is never made a hold; a press there while no trail waits is held back
  (no touch yet) until the hill's trail is there, a selected trail deselected first as a tap does, then goes in as it
  was (after 90 updates without a trail, as it was anyway). Holding the *draw-trail key* (Space, rebindable, "Draw trail
  (hold)") a left press anywhere in the field (not on a HUD button or the message band) goes in at the handle itself
  and the pointer's place one update later (one point per update reaches the simulation: both in one update would leave
  only the far one), so the trail starts at the hill and follows the pointer, for any trail kind. Without the key a far
  press draws nothing and moves nothing. Only the touches change: replays give the same game.
  Check: `tools/pc/leftdrag.sh` also runs `tools/pc/tutorial_play.gd`, level 0's whole tutorial played in the real
  window as a player plays it (main.gd's updates on the engine's physics ticks, uncapped frames, VSync off, the mouse
  in window pixels), 16:9 windowed and Exclusive fullscreen: every trail the tutorial asks for, a trail selected then
  a click and a drag on the handle, the handle held while a cancelled trail retracts, the handle moved round the screen
  and zoomed, Space + drag at do_path and clean up, trails after the tutorial. Before the change, Exclusive fullscreen:
  a trail selected at clean up, `build_trail 0 selected 43` for the rest of the level (12 failed).
  The tests now pass `--log-file build/logs/...`: run without it, every test run rotated the game's own logs in the
  user folder (`%APPDATA%/AnthillRemaster/logs`).
  `tests/chain.gd` now starts from a fresh player's progress whatever the user folder holds (upgrades, seen help boxes
  and cheats reset too): with a real save that had Speed bought it failed the upgrades checks after the win (7 FAIL);
  the game was right, the test was not isolated.
  *Menus*: the arrow keys move a highlight (the button's own "active" look; dialog choices' labels in gold), Enter taps
  the highlighted button (a finger down on its centre and up two updates later), Esc / Backspace tap the back button
  (Back, Cancel, the pause menu's Continue), Page Up / Down and the wheel turn the best scores' pages and scroll the Keys
  page; any key ends the logos. F2 HD, F3 widescreen, F11 and Alt+Enter fullscreen (bindings too). The menus' wheel no
  longer errors (`_zoom_at` read the tutorial with no level running).
- *Key hints*: each toolbar buy button's key at its top right corner and the trail pop-up's keys at its buttons' outer
  edges, in white_small_bold, fading with them; a toolbar batch, so widescreen pins them with the toolbar.
- *Tutorial texts*: the messages that talk about fingers (`tutorial_level0_step1` ... `tutorial_level1_step7`, three
  loading hints) are shown in PC wording with the current keys (`Pc.text`); the simulation still types the original's
  length (it sets the steps' timing), and the PC text is shown in step with it (`Visualizer._typed_count`).

**Checks.** With `Pc.on` false nothing differs: `tools/check_all.sh` MATCH x3, `tools/port_draws.sh level0` 22 of 22,
boot 83 of 84 (frame 700 is a level frame the boot script does not reach; it was so before), `tools/check_wide.sh` MATCH
at all four sizes, `boot_options` 11 of 11. `tests/chain.gd` runs a second game with `Pc.on`: a key ends the logos,
Options opens from the main menu with its Picture and Keys pages (every action listed), a click on a key and Q rebinds
it, a taken key swaps; Keys > Show opens the controls guide; the guide's Got it and Change keys answer a click on the
bubble and on the label, show the pressed look while held, Enter presses the highlighted one (Got it first), Left moves
the highlight to Change keys, Esc is Got it; the Reset box's No and Yes answer clicks (No keeps the progress, a click on
Yes' label resets), Esc and Enter with nothing chosen are No, Right then Enter is Yes; Esc goes back, key 1 buys as a tap on the worker button does (same food, updates and creeps; a
rebound key too), level 0's tutorial passes its scroll step with the camera keys and right-drag and its zoom step with
the wheel (Enter for Next), Esc pauses, Enter continues, P pauses and P continues: 0 fails.
Pictures (1920 x 1080, HD, widescreen, `tools/pc/shots.gd`): `build/shots/options/` - `oracle_500.png` (the original's
options menu, oracle draw list), `1920x1080_options_game.png` (the port's), `_options_game_focus`, `_options_picture`,
`_options_keys`, `_options_keys_focus` (Show highlighted), `_options_keys_bindings`, `_options_keys_end` (a slot waiting
for a key), `_options_reset`, `_options_reset_focus` (Yes highlighted, the pointer over No), `_controls_guide`,
`_controls_guide_hover` (the pointer over Change keys), `_best_scores`, `_best_scores_2` (the second page: Next
disabled), `_level_hints`, `_popup_hints`, `_main_menu`.

## The phone: Android build (2026-12-20: `tools/build_android.py`, `Pc.phone`, `game/addons/outside_files`)

`python tools/build_android.py` makes `../build/android/Anthill.apk` (beside the project folder: arm64-v8a only, Godot
4.7.2's release template from 9 Heroes' `android/build/tools/templates`, gl_compatibility, immersive, sensor landscape,
package `local.anthill.remaster`, signed with this PC's debug key `~/.android/debug.keystore`, v2 + v3 signatures,
16 KB aligned). It copies the Godot editor to `build/tools/godot` with its own settings (`._sc_`: the SDK and JDK 17
paths), so no other Godot settings change, and runs the export's ADB server on its own port (5098). It installs
nothing and talks to no phone. The game's data (json, music, sounds), the original's pictures, fonts and scenes and the
HD pictures go inside the app (`addons/outside_files`, the same folders `tools/build_release.py` puts beside
Anthill.exe); `GameRoot` finds them at `res://`.

**Phone mode** (`Pc.phone`: the `mobile` feature, or `ANTHILL_PHONE=1` on the PC; `Pc.on` is off then):
- *Real fingers* (`main.gd _touch_input`): each finger by its index, as `AnthillMainLoop::input_event` keeps them; per
  update the fingers that came down (Began), every finger down when one moved (Moved), the fingers lifted (Ended), so
  two fingers make the InputHandler's pinch zoom and two-finger pan exactly as on the original; the touch screen's
  mouse copy of the first finger is dropped. On the PC the mouse is the finger, as before.
- *No PC layer*: no keys, key hints, controls guide, Picture or Keys pages; the tutorial's original texts ("tap",
  "slide your finger"); the main menu's Exit hidden (as in the store builds). The Options volumes are kept in the
  settings file and the upgrades menu's two message boxes are shown, as on the phone.
- *Both screens of the Galaxy Z Fold 6* filled with widescreen (`Wide`, always on here): folded 2376 x 968 (2.45 : 1:
  the world reaches further left and right) and open 2160 x 1856 (1.16 : 1: further up and down), the HUD pinned to
  the edges. Tried on the PC in a window of the phone's shape (`ANTHILL_PHONE_SIZE`, default 1188 x 484, the folded
  screen at half size).
- *Back* (the gesture or key): the pause menu in a level, the menus' Back button, and on the main menu the app closes
  (through `Sound.end`); the app sent away pauses the level and the sound (Menus::OnSleep / OnWake: SetMusicPaused).

**Checked**: `ANTHILL_PHONE=1 godot --headless --audio-driver Dummy --path game -s res://tests/phone.gd` (`PHONE OK`: the
boot's taps as finger touches to level 0, which starts and plays 1200 updates with its music; the Exit hidden; the
mouse copy dropped; a two-finger pinch in level 11 zooms the camera 1.0 -> 0.5). The window in phone mode from the
recorded touches: `build/shots/phone/folded_level0_300.png`, `folded_level0_1500.png` (1188 x 484),
`unfolded_level0_1500.png` (1080 x 928). The app was built and verified (apksigner, zipalign, aapt2 badging), not
installed.

## Sound (2026-12-19: `game/audio/`, `Sound`, `LevelSounds`)

**How the original plays it** (evidence B: the decompile, and every call recorded in the oracle by
`tools/audio/oracle_sounds.py`, which swaps the oracle's silent `AudioHandler::PlayCue` / `StopCue` for loggers and hooks
the music calls and the master volumes; it writes `build/oracle/sounds/<run>.jsonl` and the cue table `cues.json`):
- `imf::AudioHandler` has **4 voices**. `PlayCue(name, mode)` looks the cue up (25 cues, from `Sounds/sounds.xml`);
  a cue lists samples (file, volume, pitch, weight; all weights 1). Mode 0 picks one uniformly (`Randomizer::Next(n)`),
  mode 1 deals them like a deck without replacement (reshuffled when empty). The voice: the next one after the last used
  that is free, else the oldest that does not loop, else the last. PlaybackMode 1 loops the whole sample. Volume =
  sample volume x master sound volume; pitch = sample pitch x the base mix rate (played as Godot's `pitch_scale`).
- The table names `Sounds/<x>.caf`, which are empty (0 bytes) in the APK; the `.wav` beside each (16-bit PCM mono,
  22050 or 44100 Hz) is what plays. `tools/convert_sounds.py` rewrites the 24 of them to `data/sound/` with ffmpeg
  (same length, rate and channels checked).
- **Music**: the World's constructor calls `StopMusic` (at once: the fade argument is not used); `World::Start` (the level
  frame 53, when the simulation's hold ends; the menu world when its loading menu's outro ends: boot frame 316) calls
  `LoadMusic(<Music> of the level XML)` and `PlayMusicLoop(0.5)` (a 0.5 s fade-in to the master music volume), then
  `RunAmbienceLoop` (cue `ambience1`, looped). Levels use `time_lapse`, `boa_vista`, `the_search_continues` or `menu`;
  the menus `menu`. Winning: `StopAllLoops`, `StopMusic`, cue `victory`; losing: the same with `loss`.
- **Master volumes**: sound 0.8, music 0.5 (`System::InitializeSystems`); the Options sliders set them on release
  (`OnSoundChanged` / `OnMusicChanged`).
- **Who plays what**: `ButtonMenuItem::Input` its item's cue (`menu_select`; the toolbar's buy buttons have none);
  `Simulator::TryBuyAnt` `menu_select`, or `menu_error` when the food is short (and at the maximum count, with the
  `game_ui_maxcount` banner); the trail pop-up's kinds `menu_select`, its cancel `menu_error`; the selected trail's
  delete `menu_error`; `Simulator::AttackTarget` the attacker's `AttackCue` (`attack`, `spit`, `spit_fast`,
  `attack_mortar`); `ReturnAnt` with a load the resource's `CollectCue` (`collect_treasure` for emerald and ruby, else
  `collect_resource`); `Audiolizer::EntityAdded` the creep's `LoopCue` looped (the bombers' `bomber_loop`),
  `EntityRemoved` its `KilledCue` when it was killed (`ant_death`, `bug_death`, `bomb`); `Simulator::NewWave` (after the
  first) `new_wave`; `Toolbar::ShowHiveWarning` `hive_warning` when no flash is on; `Toolbar::SetTimeLeft` `counter` at
  20 s and each second from 10; `TutorialSystem::Update` `text_blip_<speaker>` in each update that types more;
  `GameWonMenu::Update` `collect_resource` when a star is earned.

**The port**: `Sound` (`game/audio/sound.gd`) is the AudioHandler: the cue table as recovered, 4 `AudioStreamPlayer`
voices on the `Sound` bus with the same voice choice, a music player on the `Music` bus with the fade-in, its own
`Randomizer` for the sample choice (see DECISIONS), `world_made()` / `world_start(music)`. `LevelSounds` watches each
`LevelRun.step` (before World::Input, after it, after World::Update) and plays the level's calls from what changed, so
the simulation is untouched; the toolbar's and won screen's are played where the Visualizer and `WonMenu` run them,
menu buttons in `MenuScreen.own_input`, the PC keys' buys and pop-up choices in `PcGame`. The Options sliders set the
buses live (`Pc.apply_audio`). Closing (the window, Exit) goes through `Sound.end`: every player stopped and its
stream let go, then the program waits until the playbacks are freed (250 ms to 2 s) before quitting.

**Checked** (`game/tests/sounds.gd`: the port's calls from the same touches, per cue: counts and frames within 2):
`level0` to frame 10600: all 16 kinds equal (attack 694, text_blip_worker 446, text_blip_soldier 254,
collect_resource 60, hive_warning 49, bug_death 35, menu_select 25, counter 11, ant_death 2, menu_error, new_wave,
victory, ambience1, the music and its stops). After the win the check goes on into the menus as the window does
(`main.gd` `_to_map` -> `GameFlow.return_to_map`, as `tests/draw_frames.gd` runs it): StopMusic when the menu world
is made (10682), the menu music and `ambience1` when its loading menu's outro ends (port 10737, original 10736; the
earlier "SOUND DIFFERS: ambience1, music Music/menu.mp3, stop_music" was the check stopping at the level, not the
game); `level11` (no input, to 4700): attack 889, hive_warning 18, new_wave,
loss, music; `boot` (Play, map 0, level 0 to frame 650): StopMusic 262, menu music and ambience 316, three
menu_select. Every one: `SOUND MATCH`.

## Every level without input, and the bot (2026-12-20)

`tools/sweep.sh 240 [levels]` replays each level for 240 s with no player input (6 at a time, under the check lock) and
diffs it with the oracle's recording (`build/oracle/<level>.jsonl`, 0.1 s rows); logs `build/logs/sweep_<level>.txt`.
Levels 28 and 29 do not exist. What the sweep needed, each found at a level's first differing row and checked by tracing
it (`tools/oracle/trace_events.py`, `ANTHILL_TRACE`, `tools/compare_events.py`):

- **The behaviour machines as the original runs them** (`BehaviorMachine`): pending inputs, the transitions in boost's
  hash order, sub-machines that keep their state, at most 9 instructions per update.
- **UpdateCreeps skips dead creeps.** A creep whose +0x0c (alive) is cleared (`AddToZombieList`) does not run its AI
  for the rest of the update (level 17: a dead food bug kept drawing 24 random numbers at frame 3147).
- **GetCreep / GetCreepEx.** `GetCreep` finds living creeps of the creep list only; `GetCreepEx` also those made in this
  update. `FindPreferredTargetCreep` (cell objects in a circle of max(80, R), sorted by `SortCreeps` when there is a
  preferred list) skips a bunker whose occupant still exists (`GetCreepEx`) and clears a dead occupant.
- **Projectiles** (`Simulator::CreateProjectile`, `UpdateProjectile`; table `data/projectile_defs.json` exported by
  `tools/oracle/export_projectile_defs.py`). A projectile is an entity (it takes an id). New ones wait in +0x94 and join
  the +0x88 list after the projectile pass, which runs after the effects. Kinds: 0 mortar (straight; the arc is drawing
  only), 1 homing, 2 timed (death explosions: 0.07 s), 3 bomb, 5 anti-air (every 0.2 s `Next(0, 6)`; below 100 it flies
  straight, else turns by at most dt x 2.5, a sixth of it at random). On arrival: `DamageSplash` when the splash radius
  is > 0, else `HitTarget`; camera shake (`SetShake` keeps the larger); the definition's cue; the hit effect at a random
  angle. Kind 4 (burner, `bomber_burner`, `bomber_burner_small`): it lies where it is made for its time (+0x4c, set by
  its maker); every 0.4 s (+0x50, the first in its first update) a `DamageSplash` on its circle and its hit effect;
  no hit, shake or cue (PlayCue is only on the arrival path; both burners' cue is empty, so `projectile_cues` gets
  nothing from them); when its time is out it goes with no last splash.
- **DamageSplash**: cell objects in the circle, by the damage mask, the attacker skipped; e = distance - 0.2 x radius
  (>= 0), share = 1 - e / R; falloff 0 = full damage, 1 = damage x share.
- **HitTarget** on creeps: evasion draw; TakesNoDamage; attack type against defence type (0.5 for the same of 1/2/3);
  `wasAttacked` always; the attacker becomes the target's attacker (and calls for backup) when it is attackable and
  neither IgnoreAttackers nor NoAggro is set; SlowEffect lowers the speed factor, not below SlowResistance.
- **KillTarget**: DeathExplosion (a timed projectile), DeathExplosionShake, DeathResource, death and remains effects.
- **AttackTarget**: `CanAttackObject` (alive, group against the target mask, range, IndirectionalAttack or the angle
  segment PI / AttackAngleSegments); busy while either cooldown runs or the ammo is out; Ammo and ReloadTime; ranged
  attacks make a projectile with AttackDamage, DamageSplashRadius and DamageGroup.
- **Attack** with bunkers: a creep claims an empty bunker (+0x120 / +0x124) and, when it reaches it, becomes the
  bunker's type there (the termite hive guards); a ranged creep (def +0x0d) holds its place in range.
- **Shield bug**: `AttackedSwitchToCreep` (becomes its shielded type for StateBeat 3 s, keeping its health),
  `ShieldAttack` (splash around itself, falloff 0), `ShieldDone` (back after SwitchToCreepCoolDown).
- **Every child of `<Waves>` is a wave**: level 20 has a `<<Wave Time=40>` element (a typo in the original data); the
  original reads it as a wave, so the port does too (232 queue entries equal).
- **Push**: the pushers come from `CellSystem::GetCellObjects(circle, 0x15)`, so only ants, bugs and termites that are
  alive push; air creeps and bunkers never do (level 23).
- **Bodies dropped after the resource pass** (by a projectile's kill) have already been counted once in that update's
  drawing order (level 14).

Result (2026-12-20, `build/logs/sweep_all_3.txt`): all 34 campaign levels (1-27, 30-36) MATCH for 240 s (level 11's
recording is 180 s). Level 99 (Infinity) MATCHes too since Infinity mode's waves were ported (below).

- **Defaults are float32 too.** A definition value missing from the XML takes the constructor's default, a float32:
  MoveRotationSpeed 0.4 is 0.4000000059604645. The port's `GameData.num` returned the double 0.4, and in level 17 a
  turning firebeetle's target point landed exactly on a float32 rounding midpoint at frame 4193, rounding the other way;
  the one-bit error grew to 0.0011 by frame 8316. Found by dumping every creep's exact floats from the oracle per frame
  and recomputing the step in numpy float32.

Raw definition bytes: `tools/oracle/export_creep_defs.py` now also writes each CreepDefinition's first 0x110 bytes
(`raw`) into `data/creep_defs.json`; `CreepSim.def_u8 / def_i32 / def_f32` read the fields the port has no XML name for.

### Terror bug and AA bug (2026-12-20)

- **Suicide** (`CreepSimulator::Suicide` 0x3c3360): `Simulator::KillTarget` on itself with its own attack profile
  (definition, id, position, no target): its DeathExplosion goes off where it stands. Returns 0. Terror bugs reach it
  from MoveTarget (a preferred enemy: spitter bunker, spitter) or from TerrorHiveHunter's MoveWobbly at the hive.
- **FaceTarget** (0x3c4bb8): no target: `targetLost`, 1; else heading (+0x30) at the target and
  `UpdateTargetRotation`; once facing it `facingTarget`, 1; while turning 0.
- **AttackSimultaneous** (0x3d2078): `CellSystem::GetCellObjects(circle at its position, def+0x60 SearchRadius,
  def+0x20 AttackTargetGroup)`; `Simulator::AttackTarget` on each living creep among them (GameObject+0x40 == 0),
  in cell order; then `attackDone`, 1. AttackTarget keeps its own cooldown, so after the first shot the others in
  the same update only find it busy (as in the original).
- **Not compared with the oracle yet.** No oracle recording has a terror or AA bug: with no input, levels 8, 21 and
  25 never lift FreezeSpawnSystem (600 s recordings `build/oracle/terror/level{8,21,25}.jsonl`: bunkers and guards
  only; their first 240 s equal the old recordings), and level 8 played with only its two tutorial Next taps
  (`tools/oracle/scripts/level8.py`, `build/oracle/level8.play.jsonl`) is lost in wave 3 of 9, before they come.
  A recording needs a script that defends the hive into the later waves. The bot meets both bugs (level 8 won in
  wave 8, levels 11 and 25 to waves 9 and 5) with no "not ported" message and no script error.
- Checked: `tools/check_all.sh` MATCH x3; `tools/sweep.sh 240`: all 34 campaign levels MATCH (level 99 as before).

### The bot (`game/tests/bot.gd`, `tools/bot_all.sh`)

It plays a level through the simulator's commands (the layer the oracle's commands are fed through): worker trails to
the two closest food sources, one soldier and one spitter trail to the enemy closest to the hive (laid again when that
enemy dies or moves away), ants bought whenever the food allows, and the tutorial answered (Next, the ant a step waits to
see bought, the player signals a step waits for). It stops when the level is won or lost, or after 30 game minutes
(level 99: 10). `tools/bot_all.sh` runs every level and prints one line each with the errors and warnings Godot printed.
The bot is a check that every level runs to an end without script errors, not a good player: most later levels are
lost. Not compared with the oracle (the oracle has no bot).

### The ant bomber's airstrike (2026-12-20: `Simulator.try_order_airstrike`, `CreepSim._fly_bomb` / `_fly_home` / `_update_bomber_movement`)

- **Ordering** (`Simulator::Input`, `TryOrderAirstrike` 0x391cac): a tap that no interface and no trail drawing took
  orders an airstrike at the tap's world point 10 higher, and the input counts as taken (the camera does not pan). It
  fires only when a bomber is home (Player+0x3c["bomber"] < Player+0x20["bomber"]): the tutorial gets `sent_bomber`, a
  bomber is made at the hive (its waypoint +0x188/+0x18c the target), facing the target when it is closer than 100,
  else a random way (`NextFp(0, 2 pi)`, after the sprite-variant draw of CreateCreep), and a looping `bombcursor`
  effect (draw group 2, an entity: it takes an id) marks the target until the bombs fall.
- **BombRun**: FlyBomb --doneBombing--> FlyHome. FlyBomb drops one bomb (three with Carpet, `bomber_upgrade1`) 50
  ahead of itself once within 50 + 25 x (bombs still to come after this one) of the target: the last is `bomber_bomb`
  (AttackDamage, DamageSplashRadius), the earlier ones `bomber_bomb_small` (x 0.65 and x 0.8), falloff 1, the
  DamageGroup mask. After the last bomb (or on reaching the target first) it sets statebeat 0.5 s and a waypoint 500
  ahead, removes the cursor and sends doneBombing. FlyHome keeps that waypoint until the statebeat runs out, then
  flies to its home (the hive) and is returned to the pool there (ReturnAnt).
- **UpdateBomberMovement** (0x3df8e8): speed +0xa8 rises 40/s while bombing and falls 40/s otherwise, kept between
  MoveSpeed and 1.25 x MoveSpeed; +0x20 (0 at first; 1..13, falls only within 150 of the waypoint) is kept but only
  read by the drawing. Within 16 of the waypoint it reports arrival. Turning: within 100, at most (1 - 0.009 x
  distance) per update, dt x 20 x the angle off; further, a turn rate +0xac that gathers dt x 20 x the angle off and
  keeps (1 - 3 dt) of itself, rot + rate x dt. It then steps along that angle (UpdatePositionAndRotation towards a
  point 1000 ahead, no stop distance).
- `Simulator::AttackTargetBomb` belongs to the bomber *bug* (`FlyAttack`), not to the ant bomber: not ported here.
- The bot (`game/tests/bot.gd`) now orders airstrikes (`TryOrderAirstrike` command): at the creep a step waits to see
  dead (`ladybug_dead` in levels 1 and 31), and at the enemy closest to the hive whenever a bomber is home.
- Oracle script: `tools/oracle/scripts/level1.py` (buys the bomber, taps to send it, taps the ladybug, then sends
  bombers at the closest enemy); recording `build/oracle/level1.play.jsonl` (11 airstrikes, the ladybug killed at
  frame 1803, the level lost at 7665), oracle replays `build/oracle/level1.replay.jsonl` (2400 frames) and
  `level1.replay_in.jsonl` (600, `--input`). Port: `ANTHILL_PORT_DIR=build/port_airstrike tools/play_compare.sh level1
  2400 touches --no-tut`.
- **Result**: the first airstrike (ordered at frame 216) is equal to the oracle frame by frame: the random facing, the
  flight, the bomb, the turn away, the flight home and the return to the hive (x, y, rotation to the recording's
  decimals, food equal). The two differences left outside the bomber (an entity id short from frame 213, the camera
  from 233) were the level 1 tutorial, fixed since: see "Level 1 tutorial" below. Now the whole recording matches.

### The bomber bug (2026-12-20: `CreepSim._fly_*`, `_attack_target_bomb`)

Machine `BomberBug` (FindClosestHive, then the sub-machine FlyWobbly; every heartbeat FlyAttack, "attackDone" back
into FlyWobbly, whose state is kept). Read from the disassembly (evidence C):

- **FlyWobblyDirector** (0x3d816c): movebeat NextFp(0.3, 0.5), then Next(0, 5): 0 "flyLeft", 1 "flyRight", else
  "flyTarget". No MoveInsideWorld / MoveAwayFromObstacle check first (WobblyDirector has both).
- **FlyLeft / FlyRight** (0x3e0cdc / 0x3e0cb4): the creep's turning speed +0xac changes by dt x MoveRotationSpeed
  (def+0x80), then **UpdateFlyingMovement** (0x3e0bc4): +0x20 (the radius) is set to 15 every time; MoveInsideWorld
  first; else +0xac *= clamp(1 - dt x 0.4, 0, 1), angle = rot + (+0xac) x dt, UpdatePositionAndRotation towards the
  point 1000 ahead at that angle, step MoveSpeed x dt. Flyers never check obstacles.
- **FlyTarget** (0x3e0d04): FlyLeft when SmallestAngleDelta(rot, angle to the target) < 0, else FlyRight; without a
  target "targetLost" (no state takes it in this machine: it stays pending) and UpdateFlyingMovement.
- **FlyAttack** (0x3d8df8): Simulator::AttackTargetBomb at the point 60 ahead (FromAngle(rot) x 60), then "attackDone"
  (returns 1: the director runs again in the same update).
- **Simulator::AttackTargetBomb** (0x38d4b8): with a full magazine (Ammo <= +0x74) it drops only when a living,
  attackable object of its AttackTargetGroup (def+0x20) is in the circle of DamageSplashRadius around the point; it
  drops when +0x68 and +0x70 are both out and +0x74 > 0: +0x74 - 1, +0x6c = 0, +0x68 = AttackDelayTime, once empty
  the magazine refills with +0x70 = ReloadTime. The projectile (def+0xf4) starts at the bug's position and angle,
  aimed at the point, target 0, AttackDamage, DamageSplashRadius, linear falloff on DamageGroup. A started magazine
  keeps dropping on whatever is under it (faithful: the check is only made with a full one). The drop cue is def+0xec,
  the AttackCue (Simulator::AttackTarget plays the same field); the bomber bug has none, so a drop plays nothing (the
  bomb's arrival plays `bomb`, as every projectile's cue).

Checks: without input no bomber bug ever appears (the tutorials hold FreezeSpawnSystem until Next is pressed; the
oracle's 240 s recordings of levels 7, 12, 18, 21, 26 have none), so the 240 s sweep cannot see them. Recordings
with input: `tools/oracle/play.py <level> --script next_only --out <level>.bomber_next` (only the tutorial's Next
button; `play.py --script/--out` and `record.py --out` write under another name, never over a level's own files),
replayed in the port with `game/tests/replay_play.gd -- <level> <frames> touches <level>.bomber_next`.

Without defence the hive falls before the bomber waves (levels 7, 21, 26 with `next_only` or a simple `defend`
script). `tools/oracle/scripts/immortal_hive.py` (Next only, the hive's +0x4C put back to +0x48 after every frame;
the port's `replay_play.gd` does the same with `ANTHILL_IMMORTAL_HIVE=1`) keeps the waves coming. Recordings
`build/oracle/level21.bomber_immortal.play.jsonl` and `level26.bomber_immortal.play.jsonl` (200 s each), compared by
creep (id, type, position, hp, radius; port row f = oracle frame f + 1):

- **level 21**: identical from frame 0 to 8706. Bomber 40 appears at frame 5742 and flies the same path, over the
  hive (2 px from its centre at frame 8064), for 50 s. The first difference (frame 8712) is a terror bug: it goes
  in the original (Suicide, not ported) and stays in the port; the bomber still matches there and differs from 8748.
- **level 26**: bombers 200 and 203 (from frame 4110) match until 5088, where a termite_spitter (163, far from them)
  starts walking one frame early in the port: not a bomber difference, not looked into.
- The radius stays the definition's BaseRadius (18): UpdateFlyingMovement's 15 goes into +0x20, which is not the
  radius (+0x44).

### Level 1 tutorial (2026-12-20: `Simulator.update`, `_update_tutorial_effects`, `damage_splash`)

- **Trigger flags are taken in loops** (`Simulator::Update` 0x394a60; World::Update for CenterCamera): every
  `SetHiveHealth` (the living hive's health = Value), every `EnableUnitType` and every `DisableUnitType`
  (`Toolbar::SetButtonEnabled(Type, 1 / 0)`). The port took one EnableUnitType per update and never DisableUnitType,
  so level 1's pre_welcome kept DisableUnitType as a flag (the flag list differed from frame 0) and exit1's two
  EnableUnitType came one update apart.
- **ShowEffect** (Simulator::Update after the projectile pass, PeekFlag): while the flag is on and none is up, a
  looping effect (CreateLoopingEffectObject: angle 0, draw group 2, an entity) of its Effect at its Position, kept by
  name; when the flag goes, the effects go. Level 1's do_bombing shows `tutorial_tap` at 800;680: the entity the port
  was missing at frame 213 (every later id was one lower).
- **Flag positions** are a marker or "x;y" (Variant::AsFpVector2): spawn_bug's `CenterCamera Position=1012;484` sent
  the port's camera to (0, 0).
- **Direct hits** (`DamageSplash` 0x394058..0x394110): the profile's bool, set by FlyBomb on the last bomb: a creep
  within 6.5 of the centre that never had one (Creep+0xb0) takes 3 x the damage and gets the `game_bullseye` floater
  ("Bullseye!", an entity) first. Without it the ladybug lived at frame 1803.
- Checks: `ANTHILL_PORT_DIR=build/port_finish tools/play_compare.sh level1 2400 touches`: MATCH (tutorial included,
  no `--no-tut`); `... level1 600 touches --cam`: MATCH (camera and trail calls); the whole recording
  (`replay_play.gd` with `ANTHILL_PAST_REPLAY=1`, which plays the touches past the oracle replay log's 2400 frames,
  compared with `build/oracle/level1.play.jsonl`'s 0.1 s rows): 1277 of 1277 rows equal to the loss at 7662.

### The Burn upgrade (2026-12-20: `Upgrades.apply_projectiles`, `_update_projectile`)

`ProjectileDefinitionTable::UpdateOverrides` (0x378ef0) rebuilds the table when a level is made; with
`bomber_upgrade2` the follow-up (+0x28) of `bomber_bomb` is `bomber_burner` and of `bomber_bomb_small`
`bomber_burner_small`. `UpdateProjectile` on arrival (0x394954), after the splash, shake and cue: a projectile of the
follow-up at the arrival point, angle 0, the same profile, damage 4, the bomb's splash radius and mask, no falloff,
no direct hits, its time (+0x4c) 2.5 s. The burner then burns as described under "Projectiles" (a splash every 0.4 s).
Check: oracle recording with the upgrade, `tools/oracle/scripts/level1_burn.py` (SessionSystem::HasUpgrade answers
yes for bomber_upgrade2 only, the hive kept alive; `play.py` now runs a script's `before(bot)` before the level is
made), `build/oracle/level1.burn.play.jsonl` (120 s, 10 airstrikes); port `ANTHILL_UPGRADES=bomber_upgrade2
ANTHILL_IMMORTAL_HIVE=1 ANTHILL_PAST_REPLAY=1 replay_play.gd -- level1 7300 touches level1.burn`: 1200 of 1200 rows
equal. Without the upgrade the same replay differs from frame 444, so the burners are what is being compared.

### Sound of today's events (2026-12-20)

Recorded: `tools/audio/oracle_sounds.py level1 --frames 7700` -> `build/oracle/sounds/level1.jsonl` (the airstrike
level). `tests/sounds.gd level1` first gave `bomber_loop` 11 / 0: the bomber of an airstrike is made in World::Input
(TryOrderAirstrike), and LevelSounds only started loops for creeps made in World::Update. Now a creep that appears
during the input starts its LoopCue too. Result: all 12 kinds equal (attack 638, text_blip_bomber 132, hive_warning
19, menu_select 12, bomber_loop 11, bomb 11, new_wave 3, ...), `SOUND MATCH`; level0 and level11 still `SOUND MATCH`.
The other new events need no code: the bomber bug's drop has no cue (above), burners have none, the bombs' and
death explosions' `bomb` goes through `projectile_cues`, Suicide's kill plays the KilledCue on removal, the AA bug's
shots its AttackCue through the cool-down rule (AttackDelayTime 0.6). Not recorded in the oracle: the terror and AA
bugs' sounds.

### Terror bug, AA bug: oracle recordings with input (2026-12-20)

`tools/oracle/scripts/immortal_strike.py` (immortal hive, Next, a bomber bought whenever there is food, airstrikes at
the AA bug, the camera dragged to it, else at the enemy closest to the hive): the AA bug only shoots at flyers.
Compared by row (creeps' id, type, position, hp; score) and by counts (each type made and gone over the run):

- `level21.bomber_immortal` (existing, 200 s, immortal_hive): now **1 terror bug, its Suicide included: 2000 of
  2000 rows equal** (it was the first difference at 8712 before Suicide was ported).
- `level8.strike` (300 s, 482 touches, 2 AA bugs from 9738, 2 terror bugs from 12138): rows equal to frame 5220;
  at 5226 a ladybug starts turning in the port 3 frames before a bomb hits it (hp 276.651 vs 276.682), before any AA
  or terror bug exists; then the taps land elsewhere. Counts over the run: AA bug made 2, killed 1 in both; terror
  bugs 2 / 2 gone in both; bombers 52 vs 51; score 105 vs 145. Not found within the time cap (needs a per-frame
  oracle replay of a recording with the immortal hive, which `replay_play.py` does not do yet).
- `level25.immortal` (300 s, immortal_hive): rows equal to frame 2790; a furbug far from the hive turns differently
  from 2792 (no input then but Next). Counts: terror bugs made 4, gone 4 in both; bomber bugs 3 / 2 in both; the
  rest within one (furbug 5 vs 6 gone, termite 15 vs 16, termite_strong 8 vs 9, foodbug 4 vs 3).

Regression checks after these changes: `tools/check_all.sh` MATCH x3; `tools/sweep.sh 240`: all 35 levels MATCH
(1-27, 30-36, 99; `build/logs/sweep_finish.txt`).

## Not ported yet

Machines and instructions not ported: none known (the port prints "instruction ... not ported" once and the creep stands if one is
reached). (Infinity mode's waves are ported, see "Infinity mode" below; grenades, the spitter's upgrades, healing
food, milk larvae, DisbandGroup and obstacle pushes: "Gameplay pieces" below.)

## Gameplay pieces (2026-12-20)

Read from the machine code and checked against oracle recordings with input (`tools/oracle/scripts/gameplay.py`,
compared by `tools/gameplay_compare.sh`, below).

- **Healing food** (earth, earth_pool: ResourceDefinition+0x34 GivesHealth). `CreepSimulator::FindResource`
  (0x3d8a40), when it found one: a bug (not an ant) offered healing food gets `notFoundResource`; an ant with no home
  gets nothing (returns 1, no input); an ant whose home is unhurt (|hp - max| < 0.001) gets `notFoundResource`.
  Neither clears +0x7c (seeking). `Simulator::ReturnAnt` (0x3d7f00): healing food gives the home (or the hive) Value
  hit points, never past its maximum and only when it is hurt by 0.001 or more; no food and no score.
- **Milk larvae** (ResourceDefinition+0x1c ValuePerSecond > 0). ReturnAnt adds ValuePerSecond to the Player's food per
  second (+0x18, float32) and one to its generators (+0x1c), and shows the Score (AddScore type 1, always with a
  floater). `Simulator::Update` (0x394a60, after SetHiveHealth): Simulator+0xfc gathers the frame time (also while the
  waves are done); each whole second it loses 1.0 and the food grows by int(food per second + 0.5) (float32 add,
  truncated). Toolbar: an `icon_foodlarva` sprite per generator (SetResourceGeneratorCount 0x387df0, not playing),
  all played once on each whole second (ResourceGeneratorTick 0x381da0), placed by UpdateFoodLarvae (0x381e6c): icon i
  at (right of the label_foodlarva item - i x step, its top), step 20 or the item's width / count when they would not
  fit; drawn after the menu in one batch (Toolbar::Draw 0x384f04). The tick plays no sound.
- **DisbandGroup** (0x38a68c): every living ant of the group (+0x104) gets +0xb1 cleared, `doneSubGatherResource` and
  no waypoint (+0x188); the group goes to the zombies; its piece stays and, its group no longer found (GetEntity skips
  the dead), the next ant starts a new one. Called from HitTarget (0x3938cc): a living attacker whose definition's
  owner (+8) is not 1 (not a gatherer) that hits a piece a group carries disbands the group and does no damage, else
  it is marked seeking (+0x7c) before the damage; and from the creep branch (IsAttackable) when the hit creep carries
  in a group (+0xc0). The carried piece's follow loop skips a dead group (UpdateResource uses GetEntity).
- **Obstacle pushes** in `TrailSimulator::ActiveTrailInput` (0x3a01cc-0x3a0320): for each polygon of pf_init, the first
  edge the segment last -> new point crosses (Polygon::Intersects, nearest crossing); the new point projected on that
  edge's line (GetDir, float32 mla); if the last point is inside the polygon (crossing number, as Polygon::Intersects
  0x2f78c8: j from n-1, (yi < y <= yj) or (yj < y <= yi), mla(xi, xj - xi, (y - yi) / (yj - yi)) < x) the new point
  is the last one, else the first crossing of last -> projection, or the projection. The first polygon hit ends it.
- **Grenades** (soldier_upgrade2) and the **spitter's Rapid Fire, Goo and Splash** (spitter_upgrade0/1/2) needed no new
  simulation code: `upgrades.gd` already rewrites the definitions (DeathExplosionType death_bomb_small, damage 150,
  radius 40; the spitter's and spitter_bunker's reload, slow and splash), and KillTarget's death explosion and the
  ranged attack read the rewritten definition. They are now checked in play (below).

Tools: `tools/oracle/scripts/gameplay.py` (play.py script: waits 2 s, zooms out once, lays worker trails to the
preferred resources, fighter trails to the enemy nearest the hive, buys; ANTHILL_PLAY_SECONDS, ANTHILL_OWNED (owned
upgrades, hooks SessionSystem::HasUpgrade), ANTHILL_IMMORTAL, ANTHILL_HIVE_FLOOR, ANTHILL_WORKER_TO, ANTHILL_FIGHTERS,
ANTHILL_OBSTACLE; rows also carry the hive's hit points and the food per second); `game/tests/replay_play.gd`
ANTHILL_HIVE_FLOOR and the same two row fields; `tools/compare_rows.py` (row by row, then made / gone per creep type
and the end values); `tools/gameplay_compare.sh LEVEL NAME [frames]`; `tools/oracle/replay_play.py --rec NAME` (per
frame replay of a named recording); `tools/compare_play.py --no-origin` (leaves the camera's +0x28/+0x2c out).

The original does not zoom on a pinch begun in the level's first frames (frame 1: the oracle's zoom stays 1.0; the port's
replay zooms): the play script waits 2 s first. Ported since: "The pinch gate" below.

Also found and ported on the way (they kept the recordings apart):
- **The levels' ant limits.** LevelDefinition::Load reads Level.MaxWorkers / MaxSoldiers / MaxSpitters / MaxBombers
  (default -1) into Level+0xc0; TryBuyAnt refuses a kind whose Player count (+0x20) has reached a limit >= 0: no food
  taken, the simple banner `game_ui_maxcount` ("Ant Limit Reached!"; its hold time, ShowCustomSimpleBanner's float,
  0.5 s, read since: "The ant-limit banner" below) and `menu_error`. Only levels 26 (10 workers) and 99 (100 each) set them.
- **Slowed creeps recover.** CreepSimulator::UpdateCreeps (0x3ddab0), after the two cooldowns: while +0x130 < 1 it
  grows by (0.15 / +0x130 + 0.25) x dt (1 x dt at 0 or below), uncapped (it may pass 1 on the last step). Before,
  a Goo hit slowed a creep for good.

Checks (`ANTHILL_PORT_DIR=build/port_gameplay tools/gameplay_compare.sh ...`, 300 s recordings, rows every 0.1 s):

| recording | settings | rows equal before the first difference | what it shows |
|---|---|---|---|
| `level25.heal` | WORKER_TO=earth_pool, HIVE_FLOOR=500 | 756 of 3016 (75.7 s) | the hive healed 18 times, +10 each, on the same rows as the oracle (frames 2646-4260) |
| `level26.larva` | WORKER_TO=milk_larva, IMMORTAL | 1048 of 3016 (104.9 s) | the larva home on the same row (3054); food equal on all 3016 rows (the per-second food); end 211 = 211, food per second [1.0, 1] = [1.0, 1] |
| `level19.army` | OWNED=soldier_upgrade2, spitter_upgrade0/1/2, IMMORTAL | 300 of 3016 (30.1 s) | made / gone per type equal for soldiers 25/25, spitters 11/11, firebeetles 96 made, foodbugs, terror bugs; the port without the upgrades (control): 156 rows, soldiers 14 vs 25 made, workers 42 vs 30 |
| `level21.obstacle` | OBSTACLE, 40 s | 259 of 401 | per frame (`replay_play.py --rec`, `compare_play.py --cam --no-origin`): equal to frame 1553, camera and trail calls included |

Not settled (left after the time cap):
- **After a group delivers its piece at the hive, a worker close by moves differently on that frame** (level21.obstacle
  frame 1554, level19.army frame 1803: a jump of about 0.1-2 units). The same happens with main at 57c8ea6, so it is
  older than this work. Probably the order in which the delivered group's ants leave the push pass.
- **Obstacle pushes are not yet seen in a recording**: in level21.obstacle the scripted drag across the obstacle came
  while the tutorial's welcome held the input in both (no trail); the push code fired in the port only in a run
  whose start the oracle did not match. Needs a recording on a level whose tutorial leaves trails free at once.
- Healing food, larva and army runs diverge later (75 s, 105 s, 30 s) on fights and pushes, not on these pieces.
- The ant-limit banner: compared since (below).

Drawing (`tools/oracle/draw_frames.py level26 3060,3200 --play level26.larva --heal`, `ANTHILL_IMMORTAL_HIVE=1
tools/port_draws.sh level26.larva 3060,3200`): the larva's toolbar icon (sheet rect 1618,1598 33 x 42, at 172.9,
292.9, scale 1.2 while it plays; z = its instance depth, 1) and its place in Toolbar::Draw (after ToolbarTop, before
the banners' rect) equal on both frames. Found there and ported: **the food label's pulse** (Toolbar::SetResources:
a rise of the food sets +0xf8 = 0.2; Toolbar::Update, which runs before the simulation's update, scales the label by
GetTextScale(t) = 1 + 0.35 x (5 t)^2 while t > 0 and counts t down; +0xe8 starts at -1, so the level's start food
pulses too): oracle 1.119 at frame 3060, port equal. What still differs on those frames: the dots of the two worker
trails come in the other order (older, trail drawing). Unchanged: `level0` 22 of 22, `boot` 83 of 84, `level11_flash`
10 of 10; `level21.bomber_immortal` then differed only by the 6 objects below (the bunkers; 8 of 8 EQUAL since).

The 6 "group-0 objects of levels 20 and 21" noted under the projectiles are **not** the milk larvae: in level 21 they
stand at the 6 `bunker` creeps (sprite `bunker`, DrawGroup dirt), e.g. the oracle's 100 x 100 quad at 318.2, 736.3 and
its 12 dots (sheet 177,147, 4.5 x 4.5) around the bunker at 343.2, 761.3; the port draws one quad in colour 0 at
scale 0.74 there. The milk larvae on the ground are drawn equal. Not fixed here (creep drawing, outside this work).

### Bunkers, the pinch gate and the ant-limit banner (2026-12-20)

**Bunkers** (`Visualizer._update_objects`). A `*_bunker` creep stands in a `bunker` creep (DoNothing, TakesNoDamage,
DrawGroup dirt) made under it; its sprite `bunker` (ingame.bin, 50 frames, **no labels**) is the dirt hole
(`dirthole_gfx`, sheet 110,510 50 x 50) fading in and growing from scale 0.74 to 1.0 over frames 0-13, and from frame 8
the 12 dirt dots (`dirt_particles`: `dirt_particle_gfx`, sheet 177,147 4.5 x 4.5) spreading out to frame 18. The port held
it on frame 0 (a creep's sprite waits for its animation label, and this one has none): colour 0 (alpha key 0), scale
0.74, no dots. Visualizer::EntityAdded (0x2d0528, case 0) compares the creep definition's type with "bunker",
"shieldbug" and "shieldbug_attack" (strings behind the literal pools 0x2d1064, 0x2d1068, 0x2d18e4) and for those three
makes the root **play once** (+0xe6 = 0, a done clip back to frame 0, +0xe4 = 1, +0xe6 = 1) instead of waiting; the
bunker then runs its 50 frames and stays on the last (colour 0xfdfdfdfd: alpha 0.992). No other creep uses the
`bunker` sprite. The two shieldbug sprites have labels, so UpdateGameObjects holds them on their label as before (the
play once only shows while a label is missing). Checks: `level21.bomber_immortal` 5760-8865 **8 of 8 EQUAL** (was 0 of
8: 72 dots missing, 6 quads in colour 0); `level20.mortar` **23 of 23 EQUAL** (its frames differed by the same
objects). Pictures: `build/shots/level21_bunker_5760_side.png` (original | port before | port after, the view moved
onto three bunkers; made by `python tools/bunker_shots.py 5760 343.2 761.3`), `build/shots/level21.bomber_immortal_<f>_side.png` (whole frames;
the bunkers are off screen there).

**The pinch gate** (`GameWorld.input`). Ingame::Input (0x2ae784) hands the input to Ingame+0x50 when it holds a menu and
only otherwise calls World::Input; at a level's start +0x50 holds the level's LoadingMenu while it fades out (the same
overlay that makes Ingame::Update give the first Simulator updates dt 0, `Simulator.HOLD_UPDATES`). Measured in the
oracle (level 21, hooks on Ingame::Input, World::Input, Camera::ApplyZoomDelta): +0x50 is an AbstractMenu on level
frames 0-53 and empty from 54; World::Input is first reached on frame 54. So nothing of the World takes input then: no
pinch, pan, toolbar button, tutorial button or trail. The port returns from `GameWorld.input` while
`sim.update_count < HOLD_UPDATES` (frame f's input follows f + 1 updates: frames 0-53 are held). The InputHandler still
sees the touches (System::Input* runs), so a pinch held into frame 54 zooms from there. Check: new recording
`level21.pinch_start` (`play.py level21 --every 1 --script pinch_start --out level21.pinch_start`: a pinch on frames
1-22, the same pinch on frames 60-81, the camera's zoom in the rows' stats): the original's zoom stays 1.0 through the
first pinch; the port without the gate zoomed from frame 3 (76 of 112 rows off), with it the first pinch does nothing
and the second zooms to 0.5 as the original's, its 17 steps one row earlier than the original's rows show them (the
same offset on the second pinch only, so not the gate; not hunted). Rows: 112 of 112 equal (`tools/gameplay_compare.sh
level21 level21.pinch_start`).

**The ant-limit banner** (`Visualizer._banners`). Simulator::TryBuyAnt passes the hold time in r2 (soft float):
`mov r2, #0x3f000000` at 0x37b558, **0.5 s**; ToolbarSimpleBanner::Show stores it in +0x7c and Update counts it down
once the intro is over before it starts the outro (the countdown's Show from Toolbar::SetTimeLeft passes 0, 0x3779d4).
The buy comes from World::Input, before UserInterface::Update, so the banner's intro already advances on the frame of
the tap (the Final Wave and countdown Shows come from Simulator::Update, after it). Checked on `level26.larva` (the
refused worker buy, TryBuyAnt at frame 2689; `draw_frames.py level26 2690,2700,2712,2725,2740,2755,2770 --play
level26.larva --heal`): the banner's part of the draw list (from the banners' rect on) equal on 2700-2770 (alpha 0xdc
at 2700, white to 2725, 0xfc at 2740, 0x32 at 2755, gone at 2770; with hold 0 the port's was gone by 2740); before the
reordering the port ran one frame late. Left: on the first frame (2690, alpha 0x32) the original lays the text out on
one line at y 151 and the port on two (equal from 2700); not hunted. The rest of those frames differs by the older
worker-trail dot order. Picture: `build/shots/level26.larva_2740_side.png`.

Unchanged: `tools/check_all.sh` MATCH x3, `tools/port_draws.sh level0` 22 of 22, `boot` 83 of 84 (frame 700 as before).

## Infinity mode (level 99, 2026-12-20)

`SpawnSystem` (game/sim/spawn_system.gd) reads `<InfinityMode>` (PointFactor, WaveGroup/GroupItem, DeploymentGroup/
Deployment/SpawnPoint, SpecialEvents/Event/SpawnPoint) and, as the original's constructor does after the PreSpawns,
draws +0x90 = NextFp(100) (the Sin factors' phase) and generates the first wave. From then on `Update` makes the next
wave when the current one has ended (`end < time`, strict), before moving due entries. Read from the machine code
(`build/decompiled/game.c` 249101-252245, constants through `tools/oracle/emu.py` at Ghidra address - 0x10000):

- **Wave n** = index + 1. **Boss** when n % 5 == 0 (n > 1), else **miniboss** when n % 3 == 0 (n > 1):
  `SelectRandomWave("boss"/"miniboss", n)` takes the groups of that Type with StartWave <= n <= EndWave (-1 open),
  one at `Next(count)`; none (or a normal wave): group 0 (`default`), no draw.
- **CalculateWavePoints(n)**, float32: Constant + A; Linear + n A; Sin + sin(phase + n B) A; Squared + n^2 A;
  MinLinear sets a floor n A. Points = int(points x PointMultiplier).
- **Wave record**: start = the last wave's end (10.0 for the first), end = start + WaveTime.
- **Units**: the group's items with a creep definition, cost = CreepDefinition+0x54 (int) <= points, n within the
  item's StartWave/EndWave, MaxPlayerUpgradeLevel < 0 or >= the used stars (SpawnSystem+4 =
  `SessionSystem::GetUsedStarsCount`, the stars spent on upgrades: `LevelRun.make(..., used_stars)`, from
  `SaveData.used_stars()` in real play; 0 in the oracle checks, whose profile has none). Total = the sum of the weights.
- **Default deployment**: `Next(count)` among the first DeploymentGroup's deployments, drawn even with no units.
- **Up to 1000 picks**: r = NextFp(total); subtract weights from the first until <= 0 (the last one if never).
  Too expensive, or MaxPerWave (>= 1) reached: the unit is removed (its weight leaves the total). Else points -= cost;
  the deployment is the default, or `Next` among the unit's DeploymentGroup's; its spawn point at `Next(count)`;
  time = max(MinTimeStart, the point's TimeStart) + wave start + the point's running offset (a per-wave map by
  position name, += Interval after each use); the position from `Level::GetPosition` (areas draw x, y).
- **Special events** (from wave 2): a card from the yes/no deck (DeckPositives true, DeckNegatives false, weight 1,
  refilled without a draw); on yes, up to 100 cards from the event-name deck until one spawns. An event outside its
  StartWave/EndWave stops that card; SpawnCount (at least 1) is cut to MaxCount minus the ones already made (MaxCount
  > 0). Each spawn draws from the event's position deck (built on first use from its SpawnPoints through
  GetPosition, weight 1) and is queued at time 0 (a resource unless it is a creep type), so it comes out this update.

Checks: `tools/sweep.sh 240 level99` MATCH (2400 of 2400 snapshots, the first queue's 11 entries identical).
The oracle's level 99 recording is 240 s, so waves 1-4 (one miniboss wave, n = 3) are compared; the first boss wave
(n = 5, at 250 s) and the special events beyond wave 4 are only exercised by the bot (10 minutes, below), not compared.

## Smooth motion and the update's cost (2026-12-21: `game/draw/smoother.gd`, `Painter`, `Visualizer`)

Two problems showed up on a 144 Hz monitor, and only the second was about the monitor. The first is pacing: the game
steps 60 times a second and each step makes one draw list, so a 144 Hz screen showed every list two or three times (the
camera moved in jerks of uneven length, 59% of the frames did not move at all). The second is cost: one update took
20-38 ms on busy levels (the budget at 60 a second is 16.7 ms), so the game ran at 4-10 frames a second there whatever the
monitor, and Godot's catch-up updates made it worse (the spiral). Both are fixed without touching a rule.

**Render interpolation (follows 9 Heroes' `Smooth`: blend each thing from its previous place to the new one, snap the
long jumps).** The simulation, the input and the draw lists the tests record are exactly as before. The Painter keeps the
last two lists (`Painter.push`, from `main.gd _push`, once per update) and on every rendered frame (`_process`) paints
them blended by `Engine.get_physics_interpolation_fraction()`; the painting is one update behind. `Smoother` pairs each op
of the new list with its partner in the previous one when the list is pushed:
- **The camera first**: the list carries the camera (`"cam"`: zoom, translation); the view matrices (the plain, the
  second, the parallax, and the air groups' perspective, `Visualizer.camera_views`) are made again for the blended camera
  and substituted into every quad, `pbegin`, `static` and `fill` that used one. Zoom blends too (not over 1.3x, a cut).
- **Then the things**: a quad's model matrix is blended from its previous partner (translation lerp, the 2x2 part lerped
  too, not when it changes by over 0.4: a flip), prects' rectangles too. The partner is found by the op's key.
- **Keys** (`"keys"`: sparse, op index -> int): owner id * 512 + the quad's place in its sprite, plus a kind (sprite,
  shadow, health bar, dot, interface, floater, build dot). The HUD's and menus' quads have no owner; they take a
  generic key (batch, texture, source rectangle, ordinal) and blend the same way.
- **Snaps (drawn as is, no blend)**: no partner (a new object), a different texture or rectangle (an animation frame; it
  follows the owner's other quads' move when there is one), a jump over 24 units (a teleport, a spawn), a camera jump over
  80, and everything when the source changes (a level begins, restarts, a menu or overlay comes: `main.gd _push`'s
  `source`).
- **Extra fields only**: `keys` and `cam` are made only when `Visualizer.keys_on` is set, that is when the window paints
  smooth. The lists the tests record and the oracle compares are byte for byte as before (the draw lists of levels 0, 11,
  21, 33 at 12 frames were diffed against the unchanged program).
- **Off in tests, replays, recordings and screenshot runs** (`main.gd _smooth_wanted`: not with `shots`/`replay`, not
  headless, not when a script holds the game); on in the real window when the Picture page's **Smooth motion** is On
  (`Pc.s.smooth`, default On, saved in `settings.json`) and always on the phone. `smooth_mode` forces it for the bench.

**The setting.** The Picture page of the game's own Options menu has a row Smooth motion (On / Off) after Frame rate cap;
the page now has eight rows and scrolls (wheel, Page Up / Down, keyboard) as the Keys page does. With VSync on and no cap
`Engine.max_fps` is `max(240, 1.25 x the monitor's rate)` (`Pc.fps_limit`, as 9 Heroes does), never below the monitor.

**The update's cost** (`tools/pc/perf_split.gd`: headless, PC layer on). `Visualizer.build` was 12-14 ms of the 13-14 ms of an
update on level 33 (the simulation takes 0.2-0.5 ms): nearly all GDScript walking the toolbar. Cached now, with the same
arithmetic in the same order so the lists are identical: `GameMenu.item_state` walks the path to the clock made once (it
searched the whole sprite tree per call), `items()` and the polygon points of shapes, the instance state of a sprite at
a frame (`SceneFile.inst_state` / `active_at`: key visibility, local transform, colour, sorted once), the three sprite
walks of `SpriteDraw`, and the text layouts (`Visualizer._layout`). An update of level 33 is about 3 ms now. A frame that
runs late catches up with at most 6 updates (`Engine.max_physics_steps_per_frame`, as 9 Heroes' `STEP * 6`), so a slow
machine plays slower instead of spiralling.

**Checks.** `tools/perf_check.sh` (called by `tools/check_all.sh`): an update of level 33 must take at most 8 ms and the
draw-list build at most 6 (`PERF OK`). `tools/pc/perf_probe.gd` plays a level in a real window and prints frame times,
update and paint times and the update rate (`PROBE="level33 15 exclusive on on"`: level, seconds, windowed / full /
exclusive, VSync on / off, smooth on / off; run it with `--screen 1 --audio-driver Dummy --log-file`);
`game/tests/smooth_bench.gd` pans the camera on a script and logs the painted camera per rendered frame (the evenness of
the step, the share of frames that did not move). Numbers of 2026-12-21 (144 Hz second monitor, exclusive fullscreen,
the editor binary, so GDScript is slower than in the release export):

- Before (main): level 0 p99 frame 15.8 ms (VSync off) / 95 fps (on); level 21 160 / 69 fps, p99 66 / 49 ms; level 33
  106 / 97 fps, p99 147 / 24 ms (VSync off / on); the game itself ran slower than real time there.
- After, smooth off: VSync off 1815 / 1377 / 1675 fps (levels 0 / 21 / 33), p99 5.0 / 9.1 / 5.7 ms; VSync on 144 / 142 /
  144 fps; 60.0 updates a second (real time) everywhere.
- After, smooth on: VSync off 517 / 310 / 336 fps, p99 6.2 / 9.4 / 9.8 ms; VSync on 144 / 142 / 143 fps, 60.1 updates a
  second. One update of level 33 is 3.2 ms (p99 5 ms), one paint 1.5 ms (p99 2.8 ms).
- Painted camera in a scripted pan (`smooth_bench`, VSync on, 144 Hz): smooth off, 59% of the frames do not move and the
  step varies with a coefficient of variation of 1.19; smooth on, no frame is still and the coefficient is 0.02-0.06
  (level 33 0.021, level 11 0.032, level 0 0.060). The frames have the pan's 0.83 units step each.
